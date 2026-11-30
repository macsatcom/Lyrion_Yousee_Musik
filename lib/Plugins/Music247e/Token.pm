package Plugins::Music247e::Token;

use strict;
use warnings;

sub new {
	my ($class, $str) = @_;
	$str = '' unless defined $str;

	my %fields;
	for my $pair (split /&/, $str) {
		my ($k, $v) = split /=/, $pair, 2;
		next unless defined $k && length $k;
		$fields{$k} = defined $v ? $v : '';
	}

	return bless { raw => $str, fields => \%fields }, $class;
}

sub is_expired {
	my ($self, $now) = @_;
	my $exp = $self->{fields}{ExpiresOn};
	return 1 unless defined $exp && $exp =~ /^\d+$/;
	return $exp <= $now ? 1 : 0;
}

sub as_string {
	my ($self) = @_;
	return $self->{raw};
}

1;
