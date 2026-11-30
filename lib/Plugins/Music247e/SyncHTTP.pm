package Plugins::Music247e::SyncHTTP;

# Blocking HTTP adapter for the scanner process, same contract as HTTP.pm:
#   request({ method, url, headers, body, follow_redirects }, $cb)
#   $cb->({ code, headers => { lowercase-name => value | [values] }, body })
# The callback runs before request() returns. LWP is used directly (like
# Slim::Networking::SimpleSyncHTTP) so redirects can be disabled and no
# cookie jar is kept; Auth manages its own cookies.

use strict;
use warnings;

use HTTP::Request;
use LWP::UserAgent;

use constant TIMEOUT => 30;

sub new {
	my ($class, %args) = @_;
	return bless {
		ua => $args{ua} || do { my %ua; sub {
			$ua{ $_[0] } ||= LWP::UserAgent->new(timeout => TIMEOUT, max_redirect => $_[0], cookie_jar => undef, agent => $args{agent} || 'Mozilla/5.0');
		} },
	}, $class;
}

sub request {
	my ($self, $req, $cb) = @_;
	my $method = uc($req->{method} || 'GET');
	die "Unsupported HTTP method $method\n" unless $method eq 'GET' || $method eq 'POST';

	my $r = HTTP::Request->new($method => $req->{url});
	my $h = $req->{headers} || {};
	$r->header($_ => $h->{$_}) for keys %$h;
	$r->content($req->{body}) if defined $req->{body};

	my $ua = $self->{ua}->($req->{follow_redirects} ? 7 : 0);
	my $res = $ua->request($r);

	my $internal = $res && ($res->header('Client-Warning') || '') eq 'Internal response';
	if (!$res || ($internal && $res->code >= 500)) {
		$cb->({ code => 599, headers => {}, body => $res ? $res->message // '' : '' });
		return;
	}
	my %out;
	for my $name ($res->headers->header_field_names) {
		my @v = $res->header($name);
		$out{ lc $name } = @v > 1 ? [@v] : $v[0];
	}
	$cb->({ code => $res->code, headers => \%out, body => $res->content // '' });
	return;
}

1;
