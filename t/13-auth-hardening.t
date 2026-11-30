use strict; use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/lib", "$FindBin::Bin/../lib";
use FakeHTTP;
use Plugins::Music247e::Auth;

is(Plugins::Music247e::Auth->_form(a => "p\x{f8}\x{e6}", b => "x y"), 'a=p%C3%B8%C3%A6&b=x%20y', 'utf-8 form encoding');
is(Plugins::Music247e::Auth->_form(k => 'abc-1.2_3~'), 'k=abc-1.2_3~', 'ascii unchanged');
is(Plugins::Music247e::Auth::_urlenc("\x{20ac}"), '%E2%82%AC', 'wide char');

{
	package DyingAuth;
	our @ISA = ('Plugins::Music247e::Auth');
	our $calls = 0;
	sub _fetch_token { $calls++; die "boom\n" }
}
my $a = Plugins::Music247e::Auth->new(http => FakeHTTP->new(routes => []), service => 'yousee', username => 'u', password => 'p');
bless $a, 'DyingAuth';
my @e;
$a->get_token(sub { push @e, 'ok' }, sub { push @e, "1:$_[0]" });
is_deeply(\@e, ['1:Login failed: internal error'], 'caller failed');
is($a->{waiters}, undef, 'in-flight cleared');
$a->get_token(sub { }, sub { push @e, "2:$_[0]" });
is($DyingAuth::calls, 2, 'new attempt started');
is($e[1], '2:Login failed: internal error', 'second caller failed');

{
	package QueueDie;
	our @ISA = ('Plugins::Music247e::Auth');
	sub _fetch_token { my $s = shift; $s->get_token(sub { }, sub { push @main::q, "w:$_[0]" }); die "boom\n" }
}
our @q;
bless $a, 'QueueDie';
$a->get_token(sub { }, sub { push @q, "first:$_[0]" });
is_deeply(\@q, ['first:Login failed: internal error', 'w:Login failed: internal error'], 'queued waiters all failed') or diag explain \@q;
done_testing;
