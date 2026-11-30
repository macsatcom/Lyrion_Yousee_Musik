package Plugins::Music247e::Stream::AES;

# Pure-Perl AES-128 decryption (CBC). Table-driven; ported from spike/AESPP.pm.

use strict;
use warnings;

my (@S, @Si);
{
	my ($p, $q) = (1, 1);
	$S[0] = 0x63;
	do {
		$p = $p ^ (($p << 1) & 0xff) ^ (($p & 0x80) ? 0x1b : 0);
		$q ^= $q << 1; $q ^= $q << 2; $q ^= $q << 4; $q &= 0xff;
		$q ^= 0x09 if $q & 0x80;
		my $x = $q ^ (($q << 1 | $q >> 7) & 0xff) ^ (($q << 2 | $q >> 6) & 0xff)
		           ^ (($q << 3 | $q >> 5) & 0xff) ^ (($q << 4 | $q >> 4) & 0xff);
		$S[$p] = ($x ^ 0x63) & 0xff;
	} while ($p != 1);
	$Si[$S[$_]] = $_ for 0 .. 255;
}

sub _xt { my $a = shift; (($a << 1) ^ (($a & 0x80) ? 0x1b : 0)) & 0xff }
sub _mul { my ($a, $b) = @_; my $r = 0; while ($b) { $r ^= $a if $b & 1; $a = _xt($a); $b >>= 1 } $r }

my (@T0, @T1, @T2, @T3);
for my $x (0 .. 255) {
	my $s = $Si[$x];
	my ($e, $b, $d, $n) = (_mul($s, 14), _mul($s, 9), _mul($s, 13), _mul($s, 11));
	$T0[$x] = ($e << 24) | ($b << 16) | ($d << 8) | $n;
	$T1[$x] = ($n << 24) | ($e << 16) | ($b << 8) | $d;
	$T2[$x] = ($d << 24) | ($n << 16) | ($e << 8) | $b;
	$T3[$x] = ($b << 24) | ($d << 16) | ($n << 8) | $e;
}

sub new {
	my ($class, $key) = @_;
	die "AES key must be 16 bytes\n" unless defined $key && length($key) == 16;

	my @w = unpack 'N4', $key;
	my $rc = 1;
	for my $i (4 .. 43) {
		my $t = $w[$i - 1];
		if ($i % 4 == 0) {
			$t = (($S[($t >> 16) & 0xff] << 24) | ($S[($t >> 8) & 0xff] << 16)
			    | ($S[$t & 0xff] << 8) | $S[($t >> 24) & 0xff]) ^ ($rc << 24);
			$rc = _xt($rc);
		}
		$w[$i] = $w[$i - 4] ^ $t;
	}
	my @dk;
	for my $r (0 .. 10) {
		my @rk = @w[(10 - $r) * 4 .. (10 - $r) * 4 + 3];
		if ($r > 0 && $r < 10) {
			@rk = map { $T0[$S[($_ >> 24) & 0xff]] ^ $T1[$S[($_ >> 16) & 0xff]]
			          ^ $T2[$S[($_ >> 8) & 0xff]] ^ $T3[$S[$_ & 0xff]] } @rk;
		}
		push @dk, @rk;
	}
	return bless { dk => \@dk }, $class;
}

# Decrypts whole 16-byte blocks; no padding handling.
sub decrypt_cbc {
	my ($self, $iv, $data) = @_;
	die "IV must be 16 bytes\n" unless defined $iv && length($iv) == 16;
	die "Data length must be a multiple of 16\n" if length($data) % 16;

	my @k = @{ $self->{dk} };
	my ($p0, $p1, $p2, $p3) = unpack 'N4', $iv;
	my @out;
	my @c = unpack 'N*', $data;
	for (my $i = 0; $i < @c; $i += 4) {
		my ($c0, $c1, $c2, $c3) = @c[$i .. $i + 3];
		my $s0 = $c0 ^ $k[0]; my $s1 = $c1 ^ $k[1]; my $s2 = $c2 ^ $k[2]; my $s3 = $c3 ^ $k[3];
		my ($t0, $t1, $t2, $t3);
		for (my $r = 4; $r < 40; $r += 4) {
			$t0 = $T0[$s0 >> 24] ^ $T1[($s3 >> 16) & 255] ^ $T2[($s2 >> 8) & 255] ^ $T3[$s1 & 255] ^ $k[$r];
			$t1 = $T0[$s1 >> 24] ^ $T1[($s0 >> 16) & 255] ^ $T2[($s3 >> 8) & 255] ^ $T3[$s2 & 255] ^ $k[$r + 1];
			$t2 = $T0[$s2 >> 24] ^ $T1[($s1 >> 16) & 255] ^ $T2[($s0 >> 8) & 255] ^ $T3[$s3 & 255] ^ $k[$r + 2];
			$t3 = $T0[$s3 >> 24] ^ $T1[($s2 >> 16) & 255] ^ $T2[($s1 >> 8) & 255] ^ $T3[$s0 & 255] ^ $k[$r + 3];
			($s0, $s1, $s2, $s3) = ($t0, $t1, $t2, $t3);
		}
		push @out,
		  (($Si[$s0 >> 24] << 24) | ($Si[($s3 >> 16) & 255] << 16) | ($Si[($s2 >> 8) & 255] << 8) | $Si[$s1 & 255]) ^ $k[40] ^ $p0,
		  (($Si[$s1 >> 24] << 24) | ($Si[($s0 >> 16) & 255] << 16) | ($Si[($s3 >> 8) & 255] << 8) | $Si[$s2 & 255]) ^ $k[41] ^ $p1,
		  (($Si[$s2 >> 24] << 24) | ($Si[($s1 >> 16) & 255] << 16) | ($Si[($s0 >> 8) & 255] << 8) | $Si[$s3 & 255]) ^ $k[42] ^ $p2,
		  (($Si[$s3 >> 24] << 24) | ($Si[($s2 >> 16) & 255] << 16) | ($Si[($s1 >> 8) & 255] << 8) | $Si[$s0 & 255]) ^ $k[43] ^ $p3;
		($p0, $p1, $p2, $p3) = ($c0, $c1, $c2, $c3);
	}
	return pack 'N*', @out;
}

# Validates and removes PKCS7 padding; dies on invalid padding.
sub strip_pkcs7 {
	my ($data) = @_;
	my $len = length($data // '');
	die "Bad PKCS7 padding\n" if !$len || $len % 16;
	my $pad = ord substr($data, -1);
	die "Bad PKCS7 padding\n" if $pad < 1 || $pad > 16 || $pad > $len;
	die "Bad PKCS7 padding\n" if substr($data, -$pad) ne chr($pad) x $pad;
	return substr($data, 0, $len - $pad);
}

1;
