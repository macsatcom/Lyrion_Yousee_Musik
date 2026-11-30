#!/usr/bin/perl
# Throwaway spike: log in to YouSee, get an HLS URL for a track, analyse playlists.
use strict; use warnings;
use HTTP::Tiny; use JSON::PP; use FindBin; use lib $FindBin::Bin; use AESPP;

open my $fh, '<', 'secrets.txt' or die "secrets.txt: $!";
my %s; while (defined($_ = <$fh>)) { s/^\s+|\s+$//g; $s{lc $1} = $2 if /^(user|pass)\s*[=:]\s*(.*)$/; }
my ($user, $pass) = @s{qw(user pass)};
die "missing creds\n" unless $user && $pass;

my $http = HTTP::Tiny->new(agent => 'Mozilla/5.0', max_redirect => 7);
sub urlenc { my $t = shift; $t =~ s/([^A-Za-z0-9_.~-])/sprintf('%%%02X', ord $1)/ge; $t }
sub cookies { my $r = shift; my $sc = $r->{headers}{'set-cookie'} or return ();
  $sc = [$sc] unless ref $sc; return map { (split /;/, $_)[0] } @$sc }

my $r = $http->get('https://musik.yousee.dk/api/delegatedlogin');
print "delegatedlogin GET: $r->{status}\n";
my ($action) = $r->{content} =~ /action="([^"]+)"/ or die "BLOCKED: no form action regex match\n";
$action =~ s/&amp;/&/g;
my @ck = cookies($r);
print "cookies carried: ", scalar(@ck), "\n";
my $body = join '&', map { urlenc($_->[0]) . '=' . urlenc($_->[1]) }
  (['pf.username',$user],['pf.pass',$pass],['pf.ok','clicked'],['pf.adapterId','MusicUsernamePasswordAdapter']);
my $url = "https://login.yousee.dk$action";
my $p;
for my $hop (1..6) {
  $p = $http->post($url, { content => $body, headers => { 'content-type' => 'application/x-www-form-urlencoded', cookie => join('; ', @ck) } });
  print "login POST: $p->{status}\n";
  last unless $p->{status} =~ /^30[1237]$/;
  push @ck, cookies($p);
  my $loc = $p->{headers}{location};
  $url = $loc =~ m{^https?://} ? $loc : "https://login.yousee.dk$loc";
  # follow redirect with GET
  my $g = $http->get($url, { headers => { cookie => join('; ', @ck) } });
  print "redirect GET: $g->{status}\n";
  $p = $g; last;
}
my ($at) = $p->{content} =~ /localStorage.setItem\("accesstoken", "([^"]+)"/;
my ($rt) = $p->{content} =~ /localStorage.setItem\("refreshtoken", "([^"]+)"/;
die "BLOCKED: token regex missed (status $p->{status}, accesstoken:" . ($at?'y':'n') . ", refresh:" . ($rt?'y':'n') . ")\n" unless $at;
print "login ok, token prefix: ", substr($at,0,6), "...\n";

my $api = 'https://graphql-1458.api.247e.com/graphql';
sub gql { my ($q,$v)=@_;
  my $res = $http->post($api, { content => encode_json({query=>$q, variables=>$v}),
    headers => { 'content-type'=>'application/json', authorization=>"Bearer $at", 'accept-language'=>'da' } });
  die "GraphQL HTTP $res->{status}\n" unless $res->{success};
  return decode_json($res->{content}); }
sub resolve { my ($base,$rel)=@_; return $rel if $rel =~ m{^https?://};
  my ($host) = $base =~ m{^(https?://[^/]+)};
  return $host.$rel if $rel =~ m{^/};
  (my $dir = $base) =~ s/[?#].*//; $dir =~ s{[^/]*$}{}; return $dir.$rel; }
sub getb { my $x = $http->get(shift); die "GET failed $x->{status}\n" unless $x->{success}; $x->{content} }

# Throwaway: full track -> decrypt -> TS demux -> ADTS .aac
my $q = shift // 'Kim Larsen Joanna';
my $sr = gql('query s($criterion: String!) { search(criterion: $criterion) { tracks(first: 5) { items { id title availableToStream } } } }', {criterion=>$q});
my ($t) = grep { $_->{availableToStream} } @{ $sr->{data}{search}{tracks}{items} || [] } or die "no track\n";
print "track: $t->{id} $t->{title}\n";
my $m3u8 = gql('query p($id: ID!, $quality: StreamQuality!) { playback(trackId: $id) { full(quality: $quality) } }', {id=>$t->{id}, quality=>'KBPS_320'})->{data}{playback}{full};
my $pl = getb($m3u8);
my ($seq) = $pl =~ /#EXT-X-MEDIA-SEQUENCE:(\d+)/; $seq //= 0;
my ($kuri) = $pl =~ /#EXT-X-KEY:METHOD=AES-128,URI="([^"]+)"/ or die "no key\n";
die "explicit IV not handled\n" if $pl =~ /#EXT-X-KEY:[^\n]*IV=/;
my $dk = AESPP::expand_dec(getb(resolve($m3u8, $kuri)));
my @segs = grep { /^[^#\s]/ } split /\n/, $pl;
print "segments: ", scalar(@segs), " start seq $seq\n";

my ($pmt, $apid, $out, $cur) = (undef, undef, '', '');
open my $o, '>:raw', "$FindBin::Bin/out.aac" or die;
for my $i (0..$#segs) {
  my $ts = AESPP::decrypt_cbc($dk, pack('N4', 0, 0, 0, $seq + $i), getb(resolve($m3u8, $segs[$i])));
  for (my $p = 0; $p + 188 <= length $ts; $p += 188) {
    my $pk = substr($ts, $p, 188);
    die "lost sync seg $i\n" unless ord($pk) == 0x47;
    my ($b1, $b2, $b3) = map { ord substr($pk, $_, 1) } 1..3;
    my $pusi = $b1 & 0x40; my $pid = (($b1 & 0x1f) << 8) | $b2; my $afc = ($b3 >> 4) & 3;
    next unless $afc & 1;
    my $off = 4; $off += 1 + ord(substr($pk, 4, 1)) if $afc & 2;
    my $pay = substr($pk, $off);
    if ($pid == 0 && !defined $pmt) { my $s = substr($pay, 1 + ord $pay); $pmt = unpack('n', substr($s, 10, 2)) & 0x1fff; next }
    if (defined $pmt && $pid == $pmt && !defined $apid) {
      my $s = substr($pay, 1 + ord $pay); my $len = unpack('n', substr($s,1,2)) & 0xfff;
      my $pil = unpack('n', substr($s,10,2)) & 0xfff; my $j = 12 + $pil;
      while ($j < 3 + $len - 4) { my $st = ord substr($s,$j,1); my $ep = unpack('n', substr($s,$j+1,2)) & 0x1fff;
        my $eil = unpack('n', substr($s,$j+3,2)) & 0xfff; printf "PMT stream type 0x%02x pid %d\n", $st, $ep;
        $apid //= $ep if $st == 0x0f; $j += 5 + $eil; }
      next;
    }
    next unless defined $apid && $pid == $apid;
    if ($pusi) { $pay = substr($pay, 9 + ord substr($pay, 8, 1)); }
    print $o $pay;
  }
}
close $o;
print "wrote out.aac ", -s "$FindBin::Bin/out.aac", " bytes\n";
