use strict; use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/lib", "$FindBin::Bin/../lib";
use FakeHTTP;
use JSON::PP;
use Plugins::Music247e::Auth;

sub slurp { open my $f, '<', "$FindBin::Bin/fixtures/$_[0]" or die; local $/; <$f> }
my $PW = 'S3cr3t-PW!x';
sub mk {
	my ($routes, %o) = @_;
	my $http = FakeHTTP->new(routes => $routes);
	my @rt;
	my $a = Plugins::Music247e::Auth->new(http => $http, service => 'telmore', username => 'me@example.com',
		password => $PW, refresh_token => $o{rt}, on_refresh_token => sub { push @rt, $_[0] });
	return ($a, $http, \@rt);
}
my $tok = sub { my ($a) = @_; my ($t, $e); $a->get_token(sub { $t = shift }, sub { $e = shift }); ($t, $e) };
my @errors;

{
	my ($a, $http, $rt) = mk({ 'POST https://musik.telmore.dk/api/token' => { code => 200,
		body => encode_json({ status => 0, tokenResult => { access_token => 'ExpiresOn=9999999999&t=1', refresh_token => 'nrt' } }) } }, rt => 'old');
	my ($t) = $tok->($a);
	is($t->as_string, 'ExpiresOn=9999999999&t=1', 'refresh ok');
	is_deeply(decode_json($http->calls->[0]{body}), { refresh_token => 'old' }, 'JSON body');
	is_deeply($rt, ['nrt'], 'rt callback');
}

{
	my ($a, $http, $rt) = mk({
		'POST https://musik.telmore.dk/api/token' => { code => 401, body => '' },
		'GET https://musik.telmore.dk/api/delegatedlogin' => { code => 302, headers => { Location => 'https://id.telmore.dk/login?foo=1&session=sess%2B1' } },
		'POST https://id.telmore.dk/internal-login' => { code => 200, body => encode_json({ url => 'https://musik.telmore.dk/cb?code=z' }) },
		'GET https://musik.telmore.dk/cb' => { code => 200, body => slurp('telmore_token_page.html') },
	}, rt => 'stale');
	my ($t, $e) = $tok->($a);
	ok($t, 'login ok') or diag $e;
	is($t && $t->as_string, 'ExpiresOn=9999999999&sig=fakeaccess', 'access');
	is_deeply($rt, ['fakerefresh-new'], 'rt stored');
	my @c = @{ $http->calls };
	is($c[1]{follow_redirects}, 0, 'no redirects on delegatedlogin');
	is($c[2]{url}, 'https://id.telmore.dk/internal-login?session=sess%2B1', 'session in url');
	is_deeply(decode_json($c[2]{body}), { session => 'sess+1', username => 'me@example.com', password => $PW }, 'login body');
	is($c[3]{url}, 'https://musik.telmore.dk/cb?code=z', 'GET returned url');
}

{
	my ($a) = mk({
		'GET https://musik.telmore.dk/api/delegatedlogin' => { code => 302, headers => { Location => 'https://id.telmore.dk/l?session=s' } },
		'POST https://id.telmore.dk/internal-login' => { code => 403, body => 'denied ' . $PW },
	});
	my ($t, $e) = $tok->($a);
	is($e, 'Login failed: HTTP 403', 'non-200'); push @errors, $e;
}
{
	my ($a) = mk({ 'GET https://musik.telmore.dk/api/delegatedlogin' => { code => 200, body => '' } });
	my ($t, $e) = $tok->($a);
	like($e, qr/^Login failed: /, 'no session'); push @errors, $e;
}
{
	my ($a) = mk({
		'GET https://musik.telmore.dk/api/delegatedlogin' => { code => 302, headers => { Location => 'https://id.telmore.dk/l?session=s' } },
		'POST https://id.telmore.dk/internal-login' => { code => 200, body => encode_json({ url => 'https://musik.telmore.dk/cb' }) },
		'GET https://musik.telmore.dk/cb' => { code => 200, body => 'nothing ' . $PW },
	});
	my ($t, $e) = $tok->($a);
	is($e, 'Login failed: token not found', 'no tokens'); push @errors, $e;
}
unlike($_, qr/\Q$PW\E|me\@example/, 'no secrets in error') for @errors;
done_testing;
