use strict; use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/lib", "$FindBin::Bin/../lib";
use Plugins::Music247e::Stream::AES;

my $A = 'Plugins::Music247e::Stream::AES';
sub slurp { open my $f, '<:raw', "$FindBin::Bin/fixtures/$_[0]" or die "$_[0]: $!"; local $/; <$f> }

# FIPS-197 C.1 (ECB == CBC with zero IV for a single block)
{
	my $aes = $A->new(pack 'H*', '000102030405060708090a0b0c0d0e0f');
	my $ct  = pack 'H*', '69c4e0d86a7b0430d8cdb78070b4c55a';
	is(unpack('H*', $aes->decrypt_cbc("\0" x 16, $ct)), '00112233445566778899aabbccddeeff', 'FIPS-197 C.1');
}

# openssl-made CBC fixture
{
	my $aes = $A->new(slurp('key.bin'));
	my $iv  = pack 'H*', '000102030405060708090a0b0c0d0e0f';
	my $raw = $aes->decrypt_cbc($iv, slurp('cbc_cipher.bin'));
	is(length $raw, 64, 'padded length kept');
	is($A->can('strip_pkcs7')->($raw), slurp('cbc_plain.txt'), 'CBC matches openssl fixture');

	# split at a 16-byte boundary, carrying last ciphertext block as IV
	my $ct = slurp('cbc_cipher.bin');
	my $p1 = $aes->decrypt_cbc($iv, substr($ct, 0, 32));
	my $p2 = $aes->decrypt_cbc(substr($ct, 16, 16), substr($ct, 32));
	is($p1 . $p2, $raw, 'sliced CBC equals whole');
}

# padding
{
	my $s = \&Plugins::Music247e::Stream::AES::strip_pkcs7;
	is($s->('a' x 12 . "\4" x 4), 'a' x 12, 'strip');
	is($s->("\x10" x 16), '', 'full pad block');
	ok(!eval { $s->('a' x 15 . "\0"); 1 }, 'pad 0 rejected');
	ok(!eval { $s->('a' x 14 . "\3\3"); 1 }, 'inconsistent pad rejected');
	ok(!eval { $s->('a' x 15 . "\x11"); 1 }, 'pad > 16 rejected');
	ok(!eval { $s->('abc'); 1 }, 'bad length rejected');
}

ok(!eval { $A->new('short'); 1 }, 'bad key length dies');
done_testing;
