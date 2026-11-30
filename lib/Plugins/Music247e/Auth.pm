package Plugins::Music247e::Auth;

use strict;
use warnings;

use Plugins::Music247e::Token;
use Plugins::Music247e::Services;

sub new {
	my ($class, %args) = @_;
	my $svc = Plugins::Music247e::Services::get($args{service})
		or die "Unknown service";
	my $impl = $svc->{auth_class};
	(my $file = "$impl.pm") =~ s{::}{/}g;
	require $file;

	return bless {
		http             => $args{http},
		service          => $args{service},
		username         => $args{username},
		password         => $args{password},
		refresh_token    => $args{refresh_token},
		on_refresh_token => $args{on_refresh_token},
		token            => undef,
		waiters          => undef,
	}, $impl;
}

sub invalidate {
	my ($self) = @_;
	$self->{token} = undef;
}

sub get_token {
	my ($self, $cb_ok, $cb_err) = @_;

	my $t = $self->{token};
	if ($t && !$t->is_expired(time())) {
		$cb_ok->($t);
		return;
	}

	if ($self->{waiters}) {
		push @{ $self->{waiters} }, [$cb_ok, $cb_err];
		return;
	}
	$self->{waiters} = [[$cb_ok, $cb_err]];

	my $finish = sub {
		my ($idx, @args) = @_;
		my $w = delete $self->{waiters};
		$_->[$idx] && $_->[$idx]->(@args) for @$w;
	};

	my $ok = eval {
		$self->_fetch_token(
			sub {
				my ($access) = @_;
				my $tok = Plugins::Music247e::Token->new($access);
				$self->{token} = $tok;
				$finish->(0, $tok);
			},
			sub {
				my ($err) = @_;
				$finish->(1, $err);
			},
		);
		1;
	};
	if (!$ok && $self->{waiters}) {
		$finish->(1, 'Login failed: internal error');
	}
}

sub _set_refresh_token {
	my ($self, $rt) = @_;
	$self->{refresh_token} = $rt;
	$self->{on_refresh_token}->($rt) if defined $rt && $self->{on_refresh_token};
}

sub _urlenc {
	my ($t) = @_;
	$t = '' unless defined $t;
	utf8::encode($t);
	$t =~ s/([^A-Za-z0-9_.~-])/sprintf('%%%02X', ord $1)/ge;
	return $t;
}

sub _form {
	my ($self, @pairs) = @_;
	my @out;
	while (@pairs) {
		my ($k, $v) = splice @pairs, 0, 2;
		push @out, _urlenc($k) . '=' . _urlenc($v);
	}
	return join '&', @out;
}

# name=value pairs from a response's set-cookie header (string or arrayref)
sub _cookies {
	my ($self, $res) = @_;
	my $sc = $res->{headers}{'set-cookie'};
	return () unless defined $sc;
	$sc = [$sc] unless ref $sc;
	return grep { length } map { my ($nv) = split /;/, $_, 2; defined $nv ? $nv =~ s/^\s+|\s+$//gr : '' } @$sc;
}

sub _request {
	my ($self, $req, $cb) = @_;
	$req->{headers} ||= {};
	$req->{follow_redirects} ||= 0;
	$req->{body} = undef unless exists $req->{body};
	$self->{http}->request($req, $cb);
}

# Refresh flow shared by both services. $json: send JSON body instead of form.
sub _try_refresh {
	my ($self, $url, $json, $done_ok, $done_fail) = @_;
	my $rt = $self->{refresh_token};
	return $done_fail->() unless defined $rt && length $rt;

	my ($body, $ctype);
	if ($json) {
		require JSON::PP;
		$body  = JSON::PP::encode_json({ refresh_token => $rt });
		$ctype = 'application/json';
	}
	else {
		$body  = $self->_form(refresh_token => $rt);
		$ctype = 'application/x-www-form-urlencoded';
	}

	$self->_request({ method => 'POST', url => $url, headers => { 'Content-Type' => $ctype }, body => $body }, sub {
		my ($res) = @_;
		my $data;
		if ($res->{code} == 200) {
			require JSON::PP;
			$data = eval { JSON::PP::decode_json($res->{body}) };
		}
		my $tr = ref $data eq 'HASH' ? $data->{tokenResult} : undef;
		if (ref $data eq 'HASH' && defined $data->{status} && $data->{status} == 0
			&& ref $tr eq 'HASH' && $tr->{access_token}) {
			$self->_set_refresh_token($tr->{refresh_token});
			return $done_ok->($tr->{access_token});
		}
		# stale refresh token would keep failing
		$self->{refresh_token} = undef;
		$done_fail->();
	});
}

1;
