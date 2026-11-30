package FakeHTTP;

=head1 NAME

FakeHTTP - in-memory HTTP adapter for tests

=head1 SYNOPSIS

	my $http = FakeHTTP->new(routes => {
		'GET https://example.com/a?x=1' => { code => 200, headers => { 'Content-Type' => 'text/plain' }, body => 'ok' },
		'POST https://example.com/b'    => { code => 201, body => '{}' },
	});

	$http->request({ method => 'GET', url => 'https://example.com/a?x=1', headers => {}, body => undef, follow_redirects => 0 }, sub {
		my ($res) = @_;   # { code, headers, body, cookies }
	});

	my @calls = @{ $http->calls };   # each: { method, url, headers, body, follow_redirects }

=head1 DESCRIPTION

Implements the HTTP adapter interface used by the plugin: C<request($req, $cb)>
where C<$cb> receives a response hashref C<{ code, headers, body, cookies }>.
The callback is invoked synchronously. Every request is recorded in C<calls>.

=head1 ROUTES

Routes are keyed by C<"METHOD URL">. Lookup order:

=over

=item 1. The exact key C<"METHOD URL">, including the query string.

=item 2. The key with the query string stripped, C<"METHOD URL-without-query">.

=back

Response header names are lowercased in the delivered response, so routes
may use any casing. Missing C<headers> default to C<{}>, missing C<cookies>
to C<[]>, and missing C<body> to C<''>.

If no route matches, the callback receives C<< { code => 599, body => 'no route' } >>
so unexpected requests fail loudly.

=cut

use strict;
use warnings;

sub new {
	my ($class, %args) = @_;
	return bless {
		routes => $args{routes} || {},
		calls  => [],
	}, $class;
}

sub calls { $_[0]{calls} }

sub request {
	my ($self, $req, $cb) = @_;
	push @{ $self->{calls} }, $req;

	my $url = $req->{url};
	my $key = "$req->{method} $url";
	(my $bare = $key) =~ s/\?.*$//;

	my $route = $self->{routes}{$key} // $self->{routes}{$bare};

	unless ($route) {
		$cb->({ code => 599, headers => {}, body => 'no route', cookies => [] });
		return;
	}

	my %headers = map { lc($_) => $route->{headers}{$_} } keys %{ $route->{headers} || {} };

	$cb->({
		code    => $route->{code},
		headers => \%headers,
		body    => defined $route->{body} ? $route->{body} : '',
		cookies => $route->{cookies} || [],
	});
	return;
}

1;
