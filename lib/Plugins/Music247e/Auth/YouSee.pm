package Plugins::Music247e::Auth::YouSee;

use strict;
use warnings;
use base 'Plugins::Music247e::Auth';

my $BASE = 'https://musik.yousee.dk';

sub _fetch_token {
	my ($self, $ok, $err) = @_;
	$self->_try_refresh("$BASE/api/token", 0, $ok, sub { $self->_full_login($ok, $err) });
}

sub _full_login {
	my ($self, $ok, $err) = @_;

	$self->_request({ method => 'GET', url => "$BASE/api/delegatedlogin", follow_redirects => 1 }, sub {
		my ($res) = @_;
		return $err->("Login failed: HTTP $res->{code}") unless $res->{code} == 200;

		my ($action) = ($res->{body} // '') =~ /action="([^"]+)"/;
		return $err->('Login failed: no login form') unless $action;
		$action =~ s/&amp;/&/g;

		my @ck = $self->_cookies($res);
		my $body = $self->_form(
			'pf.username'  => $self->{username},
			'pf.pass'      => $self->{password},
			'pf.ok'        => 'clicked',
			'pf.adapterId' => 'MusicUsernamePasswordAdapter',
		);

		$self->_request({
			method  => 'POST',
			url     => "https://login.yousee.dk$action",
			headers => { 'Content-Type' => 'application/x-www-form-urlencoded', Cookie => join('; ', @ck) },
			body    => $body,
		}, sub {
			my ($p) = @_;
			push @ck, $self->_cookies($p);

			if ($p->{code} =~ /^30[1237]$/) {
				my $loc = $p->{headers}{location};
				return $err->('Login failed: redirect without location') unless $loc;
				my $url = $loc =~ m{^https?://} ? $loc : "https://login.yousee.dk$loc";
				return $self->_request({
					method  => 'GET',
					url     => $url,
					headers => { Cookie => join('; ', @ck) },
				}, sub { $self->_parse_page($_[0], $ok, $err) });
			}
			$self->_parse_page($p, $ok, $err);
		});
	});
}

sub _parse_page {
	my ($self, $res, $ok, $err) = @_;
	return $err->("Login failed: HTTP $res->{code}") unless $res->{code} == 200;

	my $page = $res->{body} // '';
	my ($at) = $page =~ /localStorage\.setItem\("accesstoken", "([^"]+)"/;
	my ($rt) = $page =~ /localStorage\.setItem\("refreshtoken", "([^"]+)"/;
	return $err->('Login failed: token not found') unless $at && $rt;

	$self->_set_refresh_token($rt);
	$ok->($at);
}

1;
