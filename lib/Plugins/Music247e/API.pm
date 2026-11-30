package Plugins::Music247e::API;

use strict;
use warnings;
no warnings "recursion";

use JSON::PP ();
use MIME::Base64 ();
use Time::HiRes ();

use Plugins::Music247e::Queries;

use constant PAGE_SIZE      => 50;
use constant MAX_PAGES      => 1000;
use constant IMAGE_SIZE     => 512;
use constant RATE_LIMIT     => 4;
use constant RATE_PERIOD    => 1;

my $JSON = JSON::PP->new->utf8->canonical;

sub new {
	my ($class, %args) = @_;
	for my $k (qw(http auth endpoint timer)) {
		die "Missing required argument '$k'" unless $args{$k};
	}
	return bless {
		http     => $args{http},
		auth     => $args{auth},
		endpoint => $args{endpoint},
		locale   => $args{locale} || 'en',
		clock    => $args{clock} || \&Time::HiRes::time,
		timer    => $args{timer},
		sent     => [],
	}, $class;
}

# Run $go once the rate limit allows another request; delayed, never dropped.
sub _throttled {
	my ($self, $go) = @_;
	my $now  = $self->{clock}->();
	my $sent = $self->{sent};
	shift @$sent while @$sent && $sent->[0] <= $now - RATE_PERIOD;
	if (@$sent >= RATE_LIMIT) {
		my $wait = $sent->[0] + RATE_PERIOD - $now;
		$wait = 0 if $wait < 0;
		$self->{timer}->($wait, sub { $self->_throttled($go) });
		return;
	}
	push @$sent, $now;
	$go->();
}

sub query {
	my ($self, $gql, $vars, $cb_ok, $cb_err) = @_;
	$self->_post($gql, $vars || {}, 0, $cb_ok, $cb_err);
}

sub _post {
	my ($self, $gql, $vars, $retried, $cb_ok, $cb_err) = @_;

	$self->{auth}->get_token(sub {
		my ($token) = @_;
		my $body = $JSON->encode({ query => $gql, variables => $vars });

		$self->_throttled(sub {
			$self->{http}->request({
				method  => 'POST',
				url     => $self->{endpoint},
				headers => {
					'Authorization'   => 'Bearer ' . $token->as_string,
					'Accept-Language' => $self->{locale},
					'Content-Type'    => 'application/json',
					'Accept'          => 'application/json',
				},
				body             => $body,
				follow_redirects => 0,
			}, sub {
				my ($res) = @_;
				my $code = $res->{code} || 0;

				if ($code == 401 || $code == 403) {
					if ($retried) {
						return $cb_err->("Authentication failed (HTTP $code)");
					}
					$self->{auth}->invalidate;
					return $self->_post($gql, $vars, 1, $cb_ok, $cb_err);
				}
				return $cb_err->('Request rejected: rate limit exceeded (HTTP 429)') if $code == 429;
				return $cb_err->("Server error (HTTP $code)") if $code >= 500;
				return $cb_err->("Unexpected HTTP status $code") if $code != 200;

				my $data = eval { $JSON->decode($res->{body}) };
				return $cb_err->('Invalid JSON in response') unless ref $data eq 'HASH';

				if (ref $data->{errors} eq 'ARRAY' && @{ $data->{errors} }) {
					my $e   = $data->{errors}[0];
					my $msg = ref $e eq 'HASH' ? $e->{message} : $e;
					return $cb_err->('GraphQL error: ' . (defined $msg ? $msg : 'unknown'));
				}
				return $cb_err->('Response has no data') unless ref $data->{data} eq 'HASH';

				$cb_ok->($data->{data});
			});
		});
	}, $cb_err);
}

# $page_path: keys into the `data` hash leading to { items, pageInfo }
sub paginate {
	my ($self, $gql, $vars, $page_path, $cb_ok, $cb_err, %opts) = @_;
	my $max   = $opts{max_items};
	my @items;
	my %seen;
	my $page = 1;
	my $after;

	my $finish = sub {
		splice @items, $max if defined $max && @items > $max;
		$cb_ok->(\@items);
	};

	my $fetch;
	$fetch = sub {
		$self->query($gql, { %{ $vars || {} }, first => PAGE_SIZE, after => $after }, sub {
			my ($data) = @_;
			my $node = $data;
			for my $k (@$page_path) {
				$node = ref $node eq 'HASH' ? $node->{$k} : undef;
				unless (ref $node eq 'HASH') {
					undef $fetch;
					return $cb_err->('Missing GraphQL page path: ' . join('/', @$page_path));
				}
			}
			push @items, @{ ref $node->{items} eq 'ARRAY' ? $node->{items} : [] };

			my $pi     = ref $node->{pageInfo} eq 'HASH' ? $node->{pageInfo} : {};
			my $cursor = $pi->{endCursor};
			if (!$pi->{hasNextPage}
				|| !defined $cursor || !length $cursor || $seen{$cursor}++
				|| $page >= MAX_PAGES
				|| (defined $max && @items >= $max)) {
				undef $fetch;
				return $finish->();
			}
			$after = $cursor;
			$page++;
			$fetch->();
		}, sub {
			undef $fetch;
			$cb_err->(@_);
		});
	};
	$fetch->();
}

sub playback_url {
	my ($self, $track_id, $kbps, $cb_ok, $cb_err) = @_;
	$self->query(Plugins::Music247e::Queries::PLAYBACK, { id => "$track_id", quality => 'KBPS_' . ($kbps || 320) }, sub {
		my ($data) = @_;
		my $pb  = ref $data->{playback} eq 'HASH' ? $data->{playback} : {};
		my $url = $pb->{full};
		return $cb_err->("Track $track_id is not available for streaming") unless $url;
		$cb_ok->($url);
	}, $cb_err);
}

sub report_playback {
	my ($self, $args, $cb) = @_;
	$cb ||= sub {};
	my $secs = int($args->{seconds} || 0);
	return $cb->() if $secs < 1;

	my @t = gmtime($args->{played_at_epoch} || time());
	my $played_at = sprintf('%04d-%02d-%02dT%02d:%02d:%02dZ', $t[5] + 1900, $t[4] + 1, @t[3, 2, 1, 0]);

	my $report = {
		playbackUrl     => $args->{url},
		playbackContext => MIME::Base64::encode_base64('catalog:track;' . $args->{track_id}, ''),
		playedSeconds   => $secs,
		playedAt        => $played_at,
	};
	$self->query(Plugins::Music247e::Queries::REPORT_PLAYBACK, { report => $report },
		sub { $cb->($_[0]) }, sub { $cb->(undef, $_[0]) });
}

1;
