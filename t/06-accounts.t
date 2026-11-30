use strict; use warnings;
use Test::More;
use lib 'lib', 't/lib';
use FakePrefs;
use Plugins::Music247e::Accounts;

my $p = FakePrefs->new;
my $A = Plugins::Music247e::Accounts->new(prefs => $p, http => bless({}, 'X'), timer => sub {}, locale => 'da');

is $A->for_client('c1'), undef, 'no accounts';
my $y = $A->add({ service => 'yousee', username => 'u', password => 'secret' });
is $y, 'yousee-1', 'id returned';
is $A->get($y)->{quality}, 320, 'default quality';
is $A->for_client('c1')->{id}, 'yousee-1', 'single auto-selected';

my $t = $A->add({ service => 'telmore', username => 't', password => 'pw', quality => 192 });
is $t, 'telmore-1';
is $A->for_client('c1'), undef, 'ambiguous';
$A->set_for_client('c1', $y); $A->set_for_client('c2', $t);
is $A->for_client('c1')->{id}, $y;
is $A->for_client('c2')->{id}, $t;

my $y2 = $A->add({ service => 'yousee', username => 'u2', password => 'x' });
is $y2, 'yousee-2';
$A->remove($y);
is $A->add({ service => 'yousee', username => 'u3', password => 'x' }), 'yousee-3', 'max+1';

eval { $A->add({ service => 'nope', username => 'a', password => 'b' }) };
like $@, qr/^Invalid account: /;
eval { $A->add({ service => 'yousee', username => 'a', password => 'secretpw', quality => 99 }) };
like $@, qr/^Invalid account: /; unlike $@, qr/secretpw/;

$A->remove($y2);
$A->set_for_client('c3', $t);
$A->remove($t);
is $A->for_client('c3')->{id}, 'yousee-3', 'fallback to only account';

my $s = $A->session($t = $A->add({ service => 'telmore', username => 't', password => 'pw' }));
is $s->{api}{endpoint}, 'https://graphql-1387.api.247e.com/graphql', 'telmore endpoint';
is $A->session($t), $s, 'cached';
my $s3 = $A->session('yousee-3');
is $s3->{api}{endpoint}, 'https://graphql-1458.api.247e.com/graphql';

$s->{auth}{on_refresh_token}->('RT1');
is $A->get($t)->{refresh_token}, 'RT1', 'refresh persisted';
is $A->session($t), $s, 'refresh keeps cache';
$A->update($t, { quality => 192 });
is $A->session($t), $s, 'quality keeps cache';
$A->update($t, { password => 'new' });
isnt $A->session($t), $s, 'rebuilt on password change';
is $A->get($t)->{refresh_token}, undef, 'token cleared on credential change';
is $A->session($t)->{auth}{refresh_token}, undef, 'new session has no old token';
my $stale = $s->{auth}{on_refresh_token};
$stale->('OLD');
is $A->get($t)->{refresh_token}, undef, 'stale closure ignored';
$A->session($t)->{auth}{on_refresh_token}->('RT2');
is $A->get($t)->{refresh_token}, 'RT2', 'current closure persists';
eval { $A->update(undef, {}) }; like $@, qr/^Invalid account: not found/;
eval { $A->remove(undef) }; like $@, qr/^Invalid account: not found/;
is $A->session('zzz'), undef;
$A->remove($t);
is $A->get($t), undef;
my $L = $A->add({ service => 'yousee', username => 'l', password => 'x' });
is $A->get($L)->{library}, 1, 'library default 1';
$A->update($L, { library => 0 });
is $A->get($L)->{library}, 0, 'library persisted';
ok !$A->library_enabled($L), 'disabled';
$p->set(accounts => [ map { my %c = %$_; delete $c{library} if $c{id} eq $L; \%c } @{ $p->get('accounts') } ]);
ok $A->library_enabled($L), 'legacy enabled';
done_testing;
