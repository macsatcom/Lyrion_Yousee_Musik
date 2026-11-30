use strict; use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/lib", "$FindBin::Bin/../lib";
use FakeHTTP;
use Plugins::Music247e::Auth;
use Plugins::Music247e::Services;

sub slurp { open my $f, '<', "$FindBin::Bin/fixtures/$_[0]" or die; local $/; <$f> }
my $PW = 'S3cr3t-PW!x';
my $json = sub { require JSON::PP; JSON::PP::encode_json($_[0]) };

sub mk {
	my ($routes, %o) = @_;
	my $http = FakeHTTP->new(routes => $routes);
	my @rt;
	my $a = Plugins::Music247e::Auth->new(http => $http, service => 'yousee', username => 'me@example.com',
		password => $PW, refresh_token => $o{rt}, on_refresh_token => sub { push @rt, $_[0] });
	return ($a, $http, \@rt);
}
my $tok = sub { my ($a) = @_; my ($t, $e); $a->get_token(sub { $t = shift }, sub { $e = shift }); ($t, $e) };

is(Plugins::Music247e::Services::get('yousee')->{endpoint}, 'https://graphql-1458.api.247e.com/graphql', 'yousee endpoint');
is(Plugins::Music247e::Services::get('telmore')->{endpoint}, 'https://graphql-1387.api.247e.com/graphql', 'telmore endpoint');
is(Plugins::Music247e::Services::get('telmore')->{experimental}, 1, 'telmore experimental');
is(Plugins::Music247e::Services::get('yousee')->{name}, 'YouSee Musik', 'name');
is(scalar(Plugins::Music247e::Services::list()), 2, 'list');

my @errors;

# (a) refresh success
{
	my ($a, $http, $rt) = mk({ 'POST https://musik.yousee.dk/api/token' => { code => 200,
		body => $json->({ status => 0, tokenResult => { access_token => 'ExpiresOn=9999999999&x=1', refresh_token => 'newrt' } }) } }, rt => 'oldrt');
	my ($t) = $tok->($a);
	is($t->as_string, 'ExpiresOn=9999999999&x=1', 'refresh token returned');
	is_deeply($rt, ['newrt'], 'on_refresh_token called');
	is(scalar @{ $http->calls }, 1, 'only one call');
	is($http->calls->[0]{body}, 'refresh_token=oldrt', 'form body');
	$tok->($a);
	is(scalar @{ $http->calls }, 1, 'cached');
	$a->invalidate; $tok->($a);
	is(scalar @{ $http->calls }, 2, 'invalidate refetches');
}

# (b) refresh status 4 -> full login
{
	my ($a, $http, $rt) = mk({
		'POST https://musik.yousee.dk/api/token' => { code => 200, body => $json->({ status => 4 }) },
		'GET https://musik.yousee.dk/api/delegatedlogin' => { code => 200, body => slurp('yousee_delegated.html'),
			headers => { 'Set-Cookie' => ['sid=abc; Path=/; Secure', 'x=1; HttpOnly'] } },
		'POST https://login.yousee.dk/as/AbCd1/resume/as/authorization.ping?a=1&b=2' => { code => 302,
			headers => { Location => '/done', 'Set-Cookie' => 'y=2; Path=/' } },
		'GET https://login.yousee.dk/done' => { code => 200, body => slurp('yousee_login_ok.html') },
	}, rt => 'stale');
	my ($t, $e) = $tok->($a);
	ok($t, 'login ok') or diag $e;
	is($t && $t->as_string, 'ExpiresOn=9999999999&sig=fakeaccess', 'access token');
	is_deeply($rt, ['fakerefresh-new'], 'new refresh stored');
	my @c = @{ $http->calls };
	is(scalar @c, 4, '4 calls');
	is($c[2]{headers}{Cookie}, 'sid=abc; x=1', 'cookies on POST');
	is($c[3]{headers}{Cookie}, 'sid=abc; x=1; y=2', 'cookies on redirect GET');
	is($c[2]{body}, 'pf.username=me%40example.com&pf.pass=' . $PW =~ s/([^A-Za-z0-9_.~-])/sprintf('%%%02X', ord $1)/ger . '&pf.ok=clicked&pf.adapterId=MusicUsernamePasswordAdapter', 'form body');
}

# direct 200 login page (no redirect), no refresh token
{
	my ($a, $http) = mk({
		'GET https://musik.yousee.dk/api/delegatedlogin' => { code => 200, body => slurp('yousee_delegated.html') },
		'POST https://login.yousee.dk/as/AbCd1/resume/as/authorization.ping?a=1&b=2' => { code => 200, body => slurp('yousee_login_ok.html') },
	});
	my ($t) = $tok->($a);
	ok($t, 'direct login'); is(scalar @{ $http->calls }, 2, 'no refresh call');
}

# (c) no form
{
	my ($a) = mk({ 'GET https://musik.yousee.dk/api/delegatedlogin' => { code => 200, body => '<html></html>' } });
	my ($t, $e) = $tok->($a);
	is($e, 'Login failed: no login form', 'no form'); push @errors, $e;
}

# (d) no tokens
{
	my ($a) = mk({
		'GET https://musik.yousee.dk/api/delegatedlogin' => { code => 200, body => slurp('yousee_delegated.html') },
		'POST https://login.yousee.dk/as/AbCd1/resume/as/authorization.ping?a=1&b=2' => { code => 200, body => '<html>bad password ' . $PW . '</html>' },
	});
	my ($t, $e) = $tok->($a);
	is($e, 'Login failed: token not found', 'no tokens'); push @errors, $e;
}

# network-ish failure
{
	my ($a) = mk({});
	my ($t, $e) = $tok->($a);
	like($e, qr/^Login failed: /, 'prefix'); push @errors, $e;
}

# (e) concurrency
{
	my ($a, $http) = mk({
		'GET https://musik.yousee.dk/api/delegatedlogin' => { code => 200, body => slurp('yousee_delegated.html') },
		'POST https://login.yousee.dk/as/AbCd1/resume/as/authorization.ping?a=1&b=2' => { code => 200, body => slurp('yousee_login_ok.html') },
	});
	my @got;
	$a->get_token(sub { push @got, 1 }, sub { fail 'err' }) for 1..2;
	is(scalar @got, 2, 'both callers served');
	is(scalar @{ $http->calls }, 2, 'one login only');
}
{
	# queued while pending: async adapter
	my @pending;
	my $http = bless {}, 'AsyncHTTP';
	{ package AsyncHTTP; our @P; sub request { push @P, [@_[1,2]] } }
	my $a = Plugins::Music247e::Auth->new(http => $http, service => 'yousee', username => 'u', password => $PW);
	my @got;
	$a->get_token(sub { push @got, 'a' }, sub {}); $a->get_token(sub { push @got, 'b' }, sub {});
	is(scalar @AsyncHTTP::P, 1, 'single in-flight request while queued');
}

unlike($_, qr/\Q$PW\E|me\@example/, 'no secrets in error') for @errors;
done_testing;
