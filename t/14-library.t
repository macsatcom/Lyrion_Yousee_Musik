use strict; use warnings; use utf8;
use Test::More;
use JSON::PP;
use lib 'lib', 't/lib';
use Plugins::Music247e::Library;
use Plugins::Music247e::Queries;

sub fx { open my $f, '<:raw', "t/fixtures/api/$_[0]" or die $!; local $/; JSON::PP->new->utf8->decode(<$f>) }

my $alb = fx('album.json')->{catalog}{album};
my $trk = fx('album_tracks.json')->{catalog}{album}{tracks}{items};
my $rows = Plugins::Music247e::Library::album_tracks('yousee', 'yousee-1', $alb, $trk);
is scalar(@$rows), 11, '11 rows';
is_deeply [map { $_->{TRACKNUM} } @$rows], [1..11], 'tracknums';
my $r = $rows->[0];
is $r->{YEAR}, '2010'; is $r->{RELEASETYPE}, 'album'; is $r->{GENRE}, 'YouSee Musik';
is $r->{ARTIST}, "S\x{f8}ren Huss"; is $r->{url}, 'music247e://yousee-1/88001253';
is $r->{EXTID}, $r->{url}; is $r->{CONTENT_TYPE}, 'aac';
is $r->{ALBUM_EXTID}, 'music247e:yousee:album:88001236';
is $r->{ARTIST_EXTID}, 'music247e:yousee:artist:36937';
is $r->{COMPILATION}, 0, 'not compilation is 0';

my @tc = map { { %$_, cover => "track-$_->{id}" } } @$trk;
my $rc = Plugins::Music247e::Library::album_tracks('yousee', 'yousee-1', { %$alb, cover => 'ALBUMCOVER' }, \@tc);
is_deeply [ map { $_->{COVER} } @$rc ], [ ('ALBUMCOVER') x 11 ], 'album rows share the album cover';
my $rn = Plugins::Music247e::Library::album_tracks('yousee', 'yousee-1', { %$alb, cover => undef }, \@tc);
is $rn->[0]{COVER}, "track-$tc[0]{id}", 'fallback to track cover';

my @t2 = map { { %$_ } } @$trk; $t2[2]{availableToStream} = JSON::PP::false;
my $r2 = Plugins::Music247e::Library::album_tracks('yousee', 'yousee-1', $alb, \@t2);
is scalar(@$r2), 10, 'unavailable skipped';

my %va = (%$alb, artist => { id => '1776', title => 'Diverse' });
my $r3 = Plugins::Music247e::Library::album_tracks('yousee', 'yousee-1', \%va, $trk);
is $r3->[0]{COMPILATION}, 1, 'compilation';

my $pt = fx('lib_playlist_tracks.json')->{playlists}{playlist}{tracks}{items};
my $pr = Plugins::Music247e::Library::playlist_tracks('yousee', 'yousee-1', $pt);
is scalar(@$pr), 10, '10 playlist rows';
is $pr->[0]{ALBUM}, $pt->[0]{album}{title}, 'album from item';
ok !exists $pr->[0]{TRACKNUM}, 'no tracknum';

my $a = Plugins::Music247e::Library::artist('yousee', fx('fav_artists.json')->{me}{favorites}{artists}{items}[0]);
is $a->{name}, 'Tool'; is $a->{extid}, 'music247e:yousee:artist:16942410';
my $p = Plugins::Music247e::Library::playlist('yousee', 'yousee-1', fx('fav_playlists.json')->{me}{playlists}{combinedPlaylists}{items}[0]);
is $p->{url}, 'music247e-playlist://yousee-1/46443611'; is $p->{title}, 'Grunge / 90er rock';

my $f1 = Plugins::Music247e::Library::fingerprint({ albums => [1,2,3], n => 2 });
is $f1, Plugins::Music247e::Library::fingerprint({ n => 2, albums => [3,1,2] }), 'order independent';
isnt $f1, Plugins::Music247e::Library::fingerprint({ albums => [1,2,4], n => 2 }), 'differs';

like Plugins::Music247e::Queries::LIB_PLAYLIST_TRACKS, qr/album \{\s+id\s+title\s+cover\(size: \$imageSize\)\s+releaseDate\s+type/;
{
	my $da = { id => 'D1', title => "\x{e6}\x{f8}\x{e5} album", artist => { id => 5, title => 'Art' } };
	my $dr = Plugins::Music247e::Library::album_tracks('yousee', 'yousee-1', $da,
		[ { id => 77, title => "S\x{f8}ren \x{e6}bler \x{e5}", duration => 100, trackNumber => 1, artist => { id => 5, title => 'Art' } } ]);
	is $dr->[0]{TITLE}, "S\x{f8}ren \x{e6}bler \x{e5}", 'danish title unchanged';
	is $dr->[0]{ALBUM}, "\x{e6}\x{f8}\x{e5} album", 'danish album unchanged';
}
done_testing;
