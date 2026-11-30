use strict; use warnings; use utf8;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/lib", "$FindBin::Bin/../lib";
use JSON::PP ();
use Plugins::Music247e::Parser;

my $P = 'Plugins::Music247e::Parser';
sub fx {
	my $f = "$FindBin::Bin/fixtures/api/$_[0].json";
	open my $fh, '<:raw', $f or die "$f: $!";
	local $/; return JSON::PP->new->utf8->decode(<$fh>);
}

my $t = $P->can('track') or BAIL_OUT('no track');
my $obj = fx('track')->{catalog}{track};
my $tr = $P->track($obj, 'acc1');
is $tr->{url}, "music247e://acc1/$obj->{id}", 'track url';
is $tr->{play}, $tr->{url}, 'play = url';
is $tr->{type}, 'audio', 'type';
is $tr->{name}, $obj->{title}, 'name';
is $tr->{line1}, $obj->{title}, 'line1';
is $tr->{artist}, $obj->{artist}{title}, 'artist';
is $tr->{album}, $obj->{album}{title}, 'album';
is $tr->{line2}, "$obj->{artist}{title} \x{2014} $obj->{album}{title}", 'line2';
is $tr->{duration}, int($obj->{duration}), 'duration';
is $tr->{image}, $obj->{cover}, 'image';

my $at = fx('album_tracks')->{catalog}{album}{tracks}{items};
my @tt = @{ $P->tracks($at, 'a') };
is scalar(@tt), scalar(@$at), 'all available tracks kept';
is $tt[0]{line2}, "S\x{f8}ren Huss", 'no album => artist only';

my @un = ({ %$obj, availableToStream => JSON::PP::false }, $obj);
is $P->track($un[0], 'a'), undef, 'unavailable track undef';
is scalar(@{ $P->tracks(\@un, 'a') }), 1, 'tracks skips unavailable';

my %noimg = %$obj; delete $noimg{cover};
ok !exists $P->track(\%noimg, 'a')->{image}, 'no image key';

my $al = $P->album(fx('album')->{catalog}{album});
is $al->{name}, 'Troen Og Ingen', 'album name';
is $al->{line2}, "S\x{f8}ren Huss", 'album line2 artist (decoded)';
is $al->{type}, 'playlist', 'album type';
is $al->{_kind}, 'album', 'album kind';
is $al->{_id}, '88001236', 'album id';
like $al->{image}, qr{512x512}, 'album image';

my $ar = $P->artist(fx('artist')->{catalog}{artist});
is $ar->{name}, "S\x{f8}ren Huss", 'artist name';
is $ar->{type}, 'link', 'artist type';
is $ar->{_kind}, 'artist', 'artist kind';
is $ar->{_id}, '36937', 'artist id';
is $P->artist({ id => '1776', title => 'Various Artists' })->{name}, 'Various Artists', 'VA';
is $P->artist({ id => '1776', title => 'x' })->{name}, 'Various Artists', 'VA by id';
ok !exists $P->artist({ id => '5', title => 'X' })->{image}, 'artist no image';
is $P->track({ %$obj, artist => { id => '1776', title => 'x' } }, 'a')->{artist}, 'Various Artists', 'track VA';

my $pl = $P->playlist(fx('playlist')->{playlists}{playlist});
is $pl->{name}, 'DANSK POP - De st\x{f8}rste danske Popfavoritter' =~ s/\\x\{f8\}/\x{f8}/r, 'playlist name';
is $pl->{type}, 'playlist', 'playlist type';
is $pl->{_kind}, 'playlist', 'playlist kind';
is $pl->{_id}, '34367376', 'playlist id';

my $items = fx('search')->{search};
ok scalar(@{ $P->albums($items->{albums}{items}) }), 'albums helper';

done_testing;
