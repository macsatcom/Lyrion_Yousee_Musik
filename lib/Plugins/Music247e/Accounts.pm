package Plugins::Music247e::Accounts;

use strict;
use warnings;
use Plugins::Music247e::Services;
use Plugins::Music247e::API;

my @FIELDS = qw(service username password refresh_token quality);

sub new {
	my ($class, %args) = @_;
	for my $k (qw(prefs http timer)) {
		die "Missing required argument '$k'" unless $args{$k};
	}
	return bless {
		prefs    => $args{prefs},
		http     => $args{http},
		timer    => $args{timer},
		locale   => $args{locale} || 'en',
		sessions => {},
	}, $class;
}

sub _all { my $a = $_[0]{prefs}->get('accounts'); return ref $a eq 'ARRAY' ? $a : [] }

sub list { return map { { %$_ } } @{ $_[0]->_all } }

sub get {
	my ($self, $id) = @_;
	return undef unless defined $id;
	for my $a (@{ $self->_all }) { return { %$a } if $a->{id} eq $id }
	return undef;
}

sub _validate {
	my ($a) = @_;
	return 'unknown service' unless Plugins::Music247e::Services::get($a->{service});
	return 'invalid quality' unless defined $a->{quality} && $a->{quality} =~ /^(?:320|192)$/;
	return undef;
}

sub library_enabled {
	my ($self, $id) = @_;
	my $a = $self->get($id) or return 0;
	return defined $a->{library} ? ($a->{library} ? 1 : 0) : 1;
}

sub add {
	my ($self, $in) = @_;
	my %a = map { $_ => $in->{$_} } @FIELDS;
	$a{quality} = 320 unless defined $a{quality};
	if (my $why = _validate(\%a)) { die "Invalid account: $why\n" }

	my $max = 0;
	for my $e (@{ $self->_all }) {
		next unless $e->{service} eq $a{service};
		my ($n) = $e->{id} =~ /-(\d+)$/;
		$max = $n if $n && $n > $max;
	}
	$a{id} = "$a{service}-" . ($max + 1);
	$a{library} = 1;
	$self->{prefs}->set(accounts => [ @{ $self->_all }, \%a ]);
	return $a{id};
}

sub update {
	my ($self, $id, $fields) = @_;
	die "Invalid account: not found\n" unless defined $id;
	my $list = [ map { { %$_ } } @{ $self->_all } ];
	my ($acc) = grep { $_->{id} eq $id } @$list or die "Invalid account: not found\n";
	my %new = %$acc;
	$new{$_} = $fields->{$_} for grep { exists $fields->{$_} } @FIELDS;
	$new{library} = $fields->{library} ? 1 : 0 if exists $fields->{library};
	if (my $why = _validate(\%new)) { die "Invalid account: $why\n" }
	my $reset = grep { ($new{$_} // '') ne ($acc->{$_} // '') } qw(service username password);
	$new{refresh_token} = undef if $reset;
	%$acc = %new;
	$self->{prefs}->set(accounts => $list);
	delete $self->{sessions}{$id} if $reset;
	return 1;
}

sub remove {
	my ($self, $id) = @_;
	die "Invalid account: not found\n" unless defined $id;
	$self->{prefs}->set(accounts => [ grep { $_->{id} ne $id } @{ $self->_all } ]);
	delete $self->{sessions}{$id};
	return 1;
}

sub for_client {
	my ($self, $client_id) = @_;
	my $sel = $self->{prefs}->client_get($client_id, 'account');
	if (defined $sel && length $sel) {
		my $a = $self->get($sel);
		return $a if $a;
	}
	my @all = $self->list;
	return @all == 1 ? $all[0] : undef;
}

sub set_for_client {
	my ($self, $client_id, $id) = @_;
	$self->{prefs}->client_set($client_id, 'account', $id);
}

sub session {
	my ($self, $id) = @_;
	my $acc = $self->get($id) or return undef;
	return $self->{sessions}{$id} if $self->{sessions}{$id};

	my $svc = Plugins::Music247e::Services::get($acc->{service});
	my $class = $svc->{auth_class};
	(my $file = "$class.pm") =~ s{::}{/}g;
	require $file;

	my $auth;
	$auth = $class->new(
		http             => $self->{http},
		service          => $acc->{service},
		username         => $acc->{username},
		password         => $acc->{password},
		refresh_token    => $acc->{refresh_token},
		on_refresh_token => sub {
			my ($tok) = @_;
			my $cur = $self->{sessions}{$id};
			return unless $cur && $cur->{auth} == $auth;
			my $list = [ map { { %$_ } } @{ $self->_all } ];
			for my $e (@$list) { $e->{refresh_token} = $tok if $e->{id} eq $id }
			$self->{prefs}->set(accounts => $list);
		},
	);
	my $api = Plugins::Music247e::API->new(
		http     => $self->{http},
		auth     => $auth,
		endpoint => $svc->{endpoint},
		locale   => $self->{locale},
		timer    => $self->{timer},
	);
	return $self->{sessions}{$id} = { auth => $auth, api => $api };
}

1;
