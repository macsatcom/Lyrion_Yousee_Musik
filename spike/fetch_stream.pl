#!/usr/bin/perl
# Throwaway spike: log in to YouSee, get an HLS URL for a track, analyse playlists.
use strict; use warnings;
use HTTP::Tiny; use JSON::PP;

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

my $sr = gql('query searchMixedSections($criterion: String!, $first: Int = 5) { search(criterion: $criterion) { tracks(first: $first) { items { id title availableToStream } } } }', {criterion=>'Kim Larsen', first=>5});
my @items = @{ $sr->{data}{search}{tracks}{items} || [] };
die "BLOCKED: no tracks: " . substr(encode_json($sr),0,300) . "\n" unless @items;
my ($t) = grep { $_->{availableToStream} } @items; $t ||= $items[0];
print "track: $t->{id} $t->{title}\n";

my $pb = gql('query playbackFull($id: ID!, $quality: StreamQuality!) { playback(trackId: $id) { full(quality: $quality) } }', {id=>$t->{id}, quality=>'KBPS_320'});
my $m3u8 = $pb->{data}{playback}{full} or die "BLOCKED: no playback url: " . substr(encode_json($pb),0,300) . "\n";
print "M3U8 URL: $m3u8\n";

sub resolve { my ($base,$rel)=@_; return $rel if $rel =~ m{^https?://};
  my ($host) = $base =~ m{^(https?://[^/]+)};
  return $host.$rel if $rel =~ m{^/};
  (my $dir = $base) =~ s/[?#].*//; $dir =~ s{[^/]*$}{}; return $dir.$rel; }
sub getb { my $x = $http->get(shift); die "GET failed $x->{status}\n" unless $x->{success}; $x->{content} }
sub hex16 { my $d = shift; join ' ', map { sprintf '%02x', ord } split //, substr($d,0,16) }

my $master = getb($m3u8);
print "---- master/first response (first 30 lines)
", join("
", (split /
/, $master)[0..(($#{[split /
/,$master]}<29)?$#{[split /
/,$master]}:29)]), "
";
my ($codecs) = $master =~ /CODECS="([^"]+)"/; print "CODECS: ", $codecs // 'none', "\n";
my $media_url = $m3u8; my $media = $master;
if ($master =~ /#EXT-X-STREAM-INF/) {
  my @l = split /\n/, $master; my $next;
  for my $i (0..$#l) { if ($l[$i] =~ /^#EXT-X-STREAM-INF/) { $next = $l[$i+1]; last } }
  $media_url = resolve($m3u8, $next); $media = getb($media_url);
  print "media URL: $media_url\n";
}
my @ml = split /\n/, $media;
print "---- media (first 30 lines)\n", join("\n", @ml[0..($#ml<29?$#ml:29)]), "\n";
print "EXT-X-MAP: ", (($media =~ /#EXT-X-MAP:(.*)/) ? $1 : 'absent'), "\n";
print "EXT-X-KEY: ", (($media =~ /#EXT-X-KEY:(.*)/) ? $1 : 'absent'), "\n";
for my $tag (qw(EXT-X-VERSION EXT-X-PLAYLIST-TYPE EXT-X-ENDLIST EXT-X-BYTERANGE EXT-X-TARGETDURATION)) { print "$tag: ", (($media =~ /#$tag:?(.*)/) ? "present $1" : 'absent'), "\n" }
if ($media =~ /#EXT-X-MAP:.*URI="([^"]+)"/) { my $d = getb(resolve($media_url,$1)); print "init segment first16: ", hex16($d), "\n"; }
my ($seg) = grep { /^[^#\s]/ } @ml;
my ($ext) = $seg =~ /\.([A-Za-z0-9]+)(?:\?|$)/;
print "first segment: $seg\nsegment ext: ", $ext // '?', "\n";
my $sd = getb(resolve($media_url,$seg));
print "segment first16: ", hex16($sd), "\n";

if ($media =~ /#EXT-X-KEY:METHOD=AES-128,URI="([^"]+)"/) {
  my $key = getb(resolve($media_url,$1));
  printf "key fetch ok, length %d bytes (not printed)\n", length $key;
  my $iv = sprintf('%032x', 1); my $kh = unpack('H*',$key);
  open my $o,'>','/tmp/opencode/seg.enc' or die; binmode $o; print $o $sd; close $o;
  my $out = `openssl enc -d -aes-128-cbc -K $kh -iv $iv -in /tmp/opencode/seg.enc 2>/dev/null | head -c 16 | xxd -p`;
  print "decrypted (key, IV=seq 1) first16: $out"; unlink '/tmp/opencode/seg.enc';
}
