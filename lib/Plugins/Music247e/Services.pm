package Plugins::Music247e::Services;

use strict;
use warnings;

my %SERVICES = (
	yousee => {
		id           => 'yousee',
		name         => 'YouSee Musik',
		endpoint     => 'https://graphql-1458.api.247e.com/graphql',
		auth_class   => 'Plugins::Music247e::Auth::YouSee',
		experimental => 0,
	},
	telmore => {
		id           => 'telmore',
		name         => 'Telmore Musik',
		endpoint     => 'https://graphql-1387.api.247e.com/graphql',
		auth_class   => 'Plugins::Music247e::Auth::Telmore',
		experimental => 1,
	},
);

sub get {
	my ($service) = @_;
	my $s = defined $service ? $SERVICES{$service} : undef;
	return $s ? { %$s } : undef;
}

sub list {
	return map { { %{ $SERVICES{$_} } } } sort keys %SERVICES;
}

1;
