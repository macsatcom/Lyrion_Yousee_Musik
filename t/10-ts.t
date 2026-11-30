use strict; use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/lib", "$FindBin::Bin/../lib";
use Plugins::Music247e::Stream::TS;

sub slurp { open my $f, '<:raw', "$FindBin::Bin/fixtures/$_[0]" or die; local $/; <$f> }
sub demux { my ($data, $n) = @_; my $ts = Plugins::Music247e::Stream::TS->new; my $o = '';
	$o .= $ts->feed(substr($data, $_, $n)) for map { $_ * $n } 0 .. int((length($data) - 1) / $n); $o }

my $data = slurp('seg_plain.ts');
my $all = demux($data, length $data);
ok(length $all > 1000, 'got audio');
is(unpack('n', $all) & 0xfff0, 0xfff0, 'starts with ADTS sync 0xFFF');
is(demux($data, 1), $all, '1-byte feeds identical');
is(demux($data, 187), $all, '187-byte feeds identical');

# synthetic stream: PAT -> PMT (ID3 0x15 first, then AAC 0x0F), ID3 packets, AAC PES
sub pkt { my ($pid, $pusi, $pay) = @_;
	my $h = pack('C n C', 0x47, ($pusi ? 0x4000 : 0) | $pid, 0x10);
	my $pad = 184 - length $pay; die if $pad < 0;
	if ($pad) { $h = pack('C n C', 0x47, ($pusi ? 0x4000 : 0) | $pid, 0x30) . ($pad == 1 ? "\0" : pack('C', $pad - 1) . "\x00" x ($pad - 1)) }
	$h . $pay }
sub psi { my ($body) = @_; my $s = $body; "\0" . $s }
my $pat = "\x00\xb0\x0d\x00\x01\xc1\x00\x00\x00\x01\xe1\x00" . "\0\0\0\0";
my $pmt = "\x02\xb0\x1d\x00\x01\xc1\x00\x00\xe1\x01\xf0\x00"
	. "\x15\xe1\x02\xf0\x00"
	. "\x0f\xe1\x01\xf0\x00" . "\0\0\0\0";
my $pes = "\x00\x00\x01\xc0\x00\x00\x80\x80\x05" . "\0" x 5;
my $adts1 = "\xff\xf1" . "A" x 20; my $adts2 = "\xff\xf1" . "B" x 20;
my $stream = pkt(0, 1, psi($pat)) . pkt(0x100, 1, psi($pmt))
	. pkt(0x102, 1, "ID3junkjunk")
	. pkt(0x101, 1, $pes . $adts1) . pkt(0x102, 0, "ID3more") . pkt(0x101, 0, $adts2);
my $got = demux($stream, length $stream);
is($got, $adts1 . $adts2 . '', 'ID3 PID dropped, PES header stripped') or diag unpack 'H*', $got;
is(demux($stream, 1), $got, 'synthetic 1-byte feeds');

# resync after garbage
{
	my $ts = Plugins::Music247e::Stream::TS->new;
	my $o = $ts->feed("junk\x47\x00junk" . $data);
	is($o, $all, 'resync over leading garbage');
}
{
	my $ts = Plugins::Music247e::Stream::TS->new;
	my $o = $ts->feed(substr($data, 0, 188 * 3)) . $ts->feed("\x00" x 7) . $ts->feed(substr($data, 188 * 3));
	ok(length $o > 0, 'recovers after mid-stream garbage');
}
done_testing;
