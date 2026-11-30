package Plugins::Music247e::HTTP;

# Adapter from the plugin's HTTP interface to Slim::Networking::SimpleAsyncHTTP:
#   request({ method, url, headers, body, follow_redirects }, $cb)
#   $cb->({ code, headers => { lowercase-name => value | [values] }, body })

use strict;
use warnings;

use URI;
use Slim::Networking::SimpleAsyncHTTP;
use Slim::Networking::Async::HTTP;
use Slim::Utils::Log;

use constant TIMEOUT => 30;

my $log = logger('plugin.music247e');

sub new { bless {}, shift }

sub _headers {
	my ($h) = @_;
	my %out;
	return \%out unless $h;
	for my $name ($h->header_field_names) {
		my @v = $h->header($name);
		$out{ lc $name } = @v > 1 ? [@v] : $v[0];
	}
	return \%out;
}

# Auth manages its own cookies; keep LMS's global jar from replaying stale ones.
sub _forget_cookies {
	my ($url) = @_;
	my $jar = eval { Slim::Networking::Async::HTTP::cookie_jar() } or return;
	my $host = eval { URI->new($url)->host } or return;
	return unless $host =~ /(?:^|\.)(?:yousee\.dk|telmore\.dk|247e\.com)$/;
	my @del;
	$jar->scan(sub {
		my (undef, $key, undef, $path, $domain) = @_;
		(my $d = $domain) =~ s/^\.//;
		push @del, [$domain, $path, $key] if $host eq $d || $host =~ /\.\Q$d\E$/;
	});
	$jar->clear(@$_) for @del;
}

sub request {
	my ($self, $req, $cb) = @_;
	my $method = uc($req->{method} || 'GET');
	my $url    = $req->{url};
	_forget_cookies($url);

	my $http = Slim::Networking::SimpleAsyncHTTP->new(
		sub {
			my ($h) = @_;
			_forget_cookies($url);
			$cb->({ code => $h->code, headers => _headers($h->headers), body => $h->content // '' });
		},
		sub {
			my ($h, $error, $res) = @_;
			_forget_cookies($url);
			if ($res && $res->code) {
				# non-2xx status, or a redirect we were asked not to follow
				my $body = eval { $res->decoded_content } // $res->content // '';
				return $cb->({ code => $res->code, headers => _headers($res->headers), body => $body });
			}
			$log->warn("HTTP $method failed: " . ($error // 'unknown error'));
			$cb->({ code => 599, headers => {}, body => $error // '' });
		},
		{
			timeout => TIMEOUT,
			($req->{follow_redirects} ? () : (maxRedirect => 0)),
		},
	);

	my @args = ($url, %{ $req->{headers} || {} });
	push @args, $req->{body} if defined $req->{body};
	if    ($method eq 'GET')  { $http->get(@args) }
	elsif ($method eq 'POST') { $http->post(@args) }
	else                      { $http->_createHTTPRequest($method => @args) }
	return;
}

1;
