#!/usr/bin/perl
# Spike: pure-Perl AES-128-CBC decrypt benchmark (T-table implementation).
use strict; use warnings;
use Time::HiRes qw(time);

# --- tables ---------------------------------------------------------------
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
sub xt { my $a = shift; (($a << 1) ^ (($a & 0x80) ? 0x1b : 0)) & 0xff }
sub mul { my ($a, $b) = @_; my $r = 0; while ($b) { $r ^= $a if $b & 1; $a = xt($a); $b >>= 1 } $r }
my (@T0, @T1, @T2, @T3);
for my $x (0 .. 255) {
    my $s = $Si[$x];
    my ($e, $b, $d, $n) = (mul($s, 14), mul($s, 9), mul($s, 13), mul($s, 11));
    $T0[$x] = ($e << 24) | ($b << 16) | ($d << 8) | $n;
    $T1[$x] = ($n << 24) | ($e << 16) | ($b << 8) | $d;
    $T2[$x] = ($d << 24) | ($n << 16) | ($e << 8) | $b;
    $T3[$x] = ($b << 24) | ($d << 16) | ($n << 8) | $e;
}

# --- key schedule (decryption round keys, equivalent inverse cipher) -------
sub expand_dec {
    my @w = unpack 'N4', shift;
    my $rc = 1;
    for my $i (4 .. 43) {
        my $t = $w[$i - 1];
        if ($i % 4 == 0) {
            $t = (($S[($t >> 16) & 0xff] << 24) | ($S[($t >> 8) & 0xff] << 16)
                | ($S[$t & 0xff] << 8) | $S[($t >> 24) & 0xff]) ^ ($rc << 24);
            $rc = xt($rc);
        }
        $w[$i] = $w[$i - 4] ^ $t;
    }
    my @dk;
    for my $r (0 .. 10) {
        my @rk = @w[(10 - $r) * 4 .. (10 - $r) * 4 + 3];
        if ($r > 0 && $r < 10) {   # apply InvMixColumns to middle round keys
            @rk = map { $T0[$S[($_ >> 24) & 0xff]] ^ $T1[$S[($_ >> 16) & 0xff]]
                      ^ $T2[$S[($_ >> 8) & 0xff]] ^ $T3[$S[$_ & 0xff]] } @rk;
        }
        push @dk, @rk;
    }
    \@dk;
}

sub decrypt_cbc {
    my ($dk, $iv, $data) = @_;
    my @k = @$dk;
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
    my $plain = pack 'N*', @out;
    my $pad = ord substr($plain, -1);
    substr($plain, -$pad) = '' if $pad >= 1 && $pad <= 16;
    $plain;
}

# --- FIPS-197 test vector (C.1, AES-128) ---------------------------------
{
    my $dk = expand_dec(pack 'H*', '000102030405060708090a0b0c0d0e0f');
    my $pt = decrypt_cbc($dk, "\0" x 16, pack('H*', '69c4e0d86a7b0430d8cdb78070b4c55a') . pack('H*', ('10' x 16)) );
    # second block is garbage padding trick; just check first block
    my $ok = unpack('H*', substr(decrypt_cbc_raw($dk, pack('H*','69c4e0d86a7b0430d8cdb78070b4c55a')), 0, 16)) eq '00112233445566778899aabbccddeeff';
    print "FIPS-197 vector: ", ($ok ? "OK" : "FAIL"), "\n";
}
sub decrypt_cbc_raw { my ($dk, $c) = @_; my $p = decrypt_cbc($dk, "\0" x 16, $c . ("\0" x 0)); $p } # no padding strip issue for check

# --- real segment ---------------------------------------------------------
my $key = do { local $/; open my $f, '<:raw', '/tmp/opencode/seg.key' or die; <$f> };
my $enc = do { local $/; open my $f, '<:raw', '/tmp/opencode/seg.enc' or die; <$f> };
my $iv  = pack 'H*', sprintf('%032x', 1);
my $dk = expand_dec($key);
my $ref = `openssl enc -d -aes-128-cbc -K @{[unpack 'H*', $key]} -iv @{[unpack 'H*', $iv]} -in /tmp/opencode/seg.enc`;
my $t = time; my $plain; $plain = decrypt_cbc($dk, $iv, $enc) for 1 .. 5; my $el = (time - $t) / 5;
printf "segment: %d bytes, matches openssl: %s\n", length $enc, ($plain eq $ref ? 'YES' : 'NO');
printf "decrypt time: %.3f s per segment = %.0f KB/s (320 kbit/s stream needs 40 KB/s) -> %.0fx realtime\n",
    $el, length($enc) / 1024 / $el, (length($enc) / 40960) / $el;
