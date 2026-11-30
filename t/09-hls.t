use strict; use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/lib", "$FindBin::Bin/../lib";
use Plugins::Music247e::Stream::HLS;

my $H = 'Plugins::Music247e::Stream::HLS';
sub slurp { open my $f, '<', "$FindBin::Bin/fixtures/$_[0]" or die; local $/; <$f> }

my $base = 'https://cdn.example.com/a/b/media.m3u8?token=xyz';
my $pl = $H->can('parse_media')->(slurp('media.m3u8'), $base);
is($pl->{key_uri}, 'https://cdn.example.com/a/b/key.bin', 'key URI resolved');
is($pl->{iv}, undef, 'no explicit IV');
is($pl->{seq}, 0, 'media sequence');
is(scalar @{ $pl->{segments} }, 4, 'four segments');
is($pl->{segments}[1]{url}, 'https://cdn.example.com/a/b/seg_enc_1.bin', 'segment URL resolved');
is_deeply([ map { $_->{seq} } @{ $pl->{segments} } ], [0, 1, 2, 3], 'seq numbers');
is($pl->{segments}[3]{duration}, 3.5, 'duration');
is($pl->{total_duration}, 15.5, 'total duration');

my $p2 = $H->can('parse_media')->("#EXTM3U\n#EXT-X-MEDIA-SEQUENCE:7\n#EXT-X-KEY:METHOD=AES-128,URI=\"/k?x=1\",IV=0x000102030405060708090A0B0C0D0E0F\n#EXTINF:4,\nhttps://o.example/s.ts\n#EXTINF:4,\n../s2.ts\n", $base);
is(unpack('H*', $p2->{iv}), '000102030405060708090a0b0c0d0e0f', 'explicit IV');
is($p2->{key_uri}, 'https://cdn.example.com/k?x=1', 'absolute-path key');
is($p2->{segments}[0]{seq}, 7, 'first seq from MEDIA-SEQUENCE');
is($p2->{segments}[0]{url}, 'https://o.example/s.ts', 'absolute URL kept');
is($p2->{segments}[1]{url}, 'https://cdn.example.com/a/s2.ts', '.. resolved');

my $p3 = $H->can('parse_media')->("#EXTM3U\n#EXTINF:4,\ns.ts\n", $base);
is($p3->{key_uri}, undef, 'no key');

for my $bad (
	["#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\nv.m3u8\n", 'master'],
	["#EXTM3U\n#EXT-X-MAP:URI=\"init.mp4\"\n#EXTINF:4,\ns.m4s\n", 'MAP'],
	["#EXTM3U\n#EXT-X-KEY:METHOD=SAMPLE-AES,URI=\"k\"\n#EXTINF:4,\ns.ts\n", 'SAMPLE-AES'],
) {
	ok(!eval { $H->can('parse_media')->($bad->[0], $base); 1 }, "dies: $bad->[1]");
	like($@, qr/^Unsupported stream: /, "message: $bad->[1]");
}
ok(eval { $H->can('parse_media')->("#EXTM3U\n#EXT-X-KEY:METHOD=NONE\n#EXTINF:4,\ns.ts\n", $base); 1 }, 'METHOD=NONE ok');
done_testing;
