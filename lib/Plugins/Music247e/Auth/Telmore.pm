package Plugins::Music247e::Auth::Telmore;

use strict;
use warnings;
use base 'Plugins::Music247e::Auth';
use JSON::PP ();

my $BASE = 'https://musik.telmore.dk';

sub _fetch_token {
	my ($self, $ok, $err) = @_;
	$self->_try_refresh("$BASE/api/token", 1, $ok, sub { $self->_full_login($ok, $err) });
}

sub _full_login {
	my ($self, $ok, $err) = @_;

	$self->_request({ method => 'GET', url => "$BASE/api/delegatedlogin", follow_redirects => 0 }, sub {
		my ($res) = @_;
		my $loc = $res->{headers}{location} // '';
		my ($q) = $loc =~ /\?([^#]*)/;
		my ($session) = ($q // '') =~ /(?:^|&)session=([^&]+)/;
		return $err->('Login failed: no session') unless $session;
		$session =~ s/%([0-9A-Fa-f]{2})/chr hex $1/ge;

		$self->_request({
			method  => 'POST',
			url     => "https://id.telmore.dk/internal-login?session=" . Plugins::Music247e::Auth::_urlenc($session),
			headers => { 'Content-Type' => 'application/json' },
			body    => JSON::PP::encode_json({
				session  => $session,
				username => $self->{username},
				password => $self->{password},
			}),
		}, sub {
			my ($p) = @_;
			return $err->("Login failed: HTTP $p->{code}") unless $p->{code} == 200;
			my $data = eval { JSON::PP::decode_json($p->{body}) };
			my $url = ref $data eq 'HASH' ? $data->{url} : undef;
			return $err->('Login failed: no redirect url') unless $url;

			$self->_request({ method => 'GET', url => $url, follow_redirects => 1 }, sub {
				my ($t) = @_;
				return $err->("Login failed: HTTP $t->{code}") unless $t->{code} == 200;
				my $page = $t->{body} // '';
				my ($at) = $page =~ /accessToken:\s*"([^"]+)"/;
				my ($rt) = $page =~ /refreshToken:\s*"([^"]+)"/;
				return $err->('Login failed: token not found') unless $at && $rt;
				$self->_set_refresh_token($rt);
				$ok->($at);
			});
		});
	});
}

1;
