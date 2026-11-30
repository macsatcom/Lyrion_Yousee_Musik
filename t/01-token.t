use strict;
use warnings;
use Test::More;

use_ok('Plugins::Music247e::Token');

my $raw = 'ExpiresOn=2000000000&X=1';
my $t = Plugins::Music247e::Token->new($raw);

ok(!$t->is_expired(1_900_000_000), 'not expired before ExpiresOn');
ok($t->is_expired(2_000_000_000), 'expired at ExpiresOn');
ok($t->is_expired(2_000_000_001), 'expired after ExpiresOn');

my $no_exp = Plugins::Music247e::Token->new('X=1&Y=2');
ok($no_exp->is_expired(0), 'token without ExpiresOn is expired');

is($t->as_string, $raw, 'as_string round-trips');
is($no_exp->as_string, 'X=1&Y=2', 'as_string round-trips without ExpiresOn');

done_testing;
