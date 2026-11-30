package Plugins::Music247e::ProtocolHandler;

# music247e://<account>/<track> handler. getNextTrack resolves the HLS playback
# URL; new() starts a Stream::Pipeline that downloads, decrypts and demuxes it
# to ADTS (aac), served non-blocking through sysread.

use strict;
use warnings;

use base qw(IO::Handle);

use Time::HiRes ();

use Slim::Utils::Errno;
use Slim::Utils::Log;

use Plugins::Music247e::Parser;
use Plugins::Music247e::Queries;
use Plugins::Music247e::Stream::Pipeline;

use constant URL_MAX_AGE => 25 * 60;
use constant META_MAX    => 2000;

my $log = logger('plugin.music247e');

my %deps;     # accounts, http, timer
my %META;     # url => { title, artist, album, cover, duration }
my @META_ORDER;
my %PENDING;  # url => 1 while metadata is being fetched

sub init { my ($class, %a) = @_; %deps = %a }

sub parse_url {
	my ($url) = @_;
	return ($url // '') =~ m{^music247e://([^/]+)/([^/?#]+)} ? ($1, $2) : ();
}

sub cache_tracks {
	my ($class, $items) = @_;
	for my $i (@{ $items || [] }) {
		next unless $i->{url};
		push @META_ORDER, $i->{url} unless $META{ $i->{url} };
		$META{ $i->{url} } = {
			title    => $i->{name},
			artist   => $i->{artist},
			album    => $i->{album},
			cover    => $i->{image},
			duration => $i->{duration},
		};
	}
	delete $META{ shift @META_ORDER } while @META_ORDER > META_MAX;
}

sub meta_for { $META{ $_[1] // '' } }

sub isRemote       { 1 }
sub isAudio        { 1 }
sub canDirectStream { 0 }
sub formatOverride { 'aac' }

sub contentType { 'aac' }

sub canSeek {
	my ($class, $client, $song) = @_;
	return $song && $song->duration ? 1 : 0;
}

sub getSeekData {
	my ($class, $client, $song, $newtime) = @_;
	return { timeOffset => $newtime };
}

sub _api {
	my ($account_id) = @_;
	my $acc = $deps{accounts} && $deps{accounts}->get($account_id) or return;
	my $s = eval { $deps{accounts}->session($account_id) } or return;
	return ($s->{api}, $acc);
}

# Fetch the playback URL (cached on the song for URL_MAX_AGE).
sub _playback_url {
	my ($song, $ok, $fail, $force) = @_;
	my $url = $song->track->url;
	my ($account_id, $track_id) = parse_url($url) or return $fail->("Invalid URL $url");

	my $cached = $song->pluginData('music247e_url');
	my $at     = $song->pluginData('music247e_url_at') || 0;
	return $ok->($cached) if !$force && $cached && time() - $at < URL_MAX_AGE;

	my ($api, $acc) = _api($account_id);
	return $fail->("Unknown account $account_id") unless $api;

	$api->playback_url($track_id, $acc->{quality} || 320, sub {
		my ($pb) = @_;
		$song->pluginData(music247e_url    => $pb);
		$song->pluginData(music247e_url_at => time());
		$ok->($pb);
	}, $fail);
}

# Called by the Pipeline when a fetch fails mid-stream (e.g. after a long pause)
sub _refresh_url {
	my ($song, $code, $cb) = @_;
	my $age = time() - ($song->pluginData('music247e_url_at') || 0);
	my $expired = ($code && $code =~ /^(?:401|403|404|410)$/) || $age >= URL_MAX_AGE;
	return $cb->(undef) unless $expired;
	$log->info("Playback URL expired (HTTP " . ($code // '?') . ", age ${age}s), refreshing");
	_playback_url($song, $cb, sub {
		$log->error("Playback URL refresh failed: $_[0]");
		$cb->(undef);
	}, 1);
}

sub getNextTrack {
	my ($class, $song, $successCb, $errorCb) = @_;
	my $url = $song->track->url;

	if (my $m = $META{$url}) {
		$song->duration($m->{duration}) if $m->{duration};
	}
	else {
		$class->_fetch_meta($url, $song->master, sub {
			my $m = $META{$url};
			$song->duration($m->{duration}) if $m && $m->{duration} && !$song->duration;
		});
	}

	_playback_url($song, sub { $successCb->() }, sub {
		my ($err) = @_;
		$log->error("Cannot play $url: $err");
		$errorCb->('PLUGIN_MUSIC247E_PLAYBACK_ERROR', $url);
	});
}

sub new {
	my ($class, $args) = @_;
	my $song   = $args->{song} or return;
	my $client = $args->{client};

	my $self = $class->SUPER::new;
	my $seek = $song->seekdata;
	my $start = $seek && $seek->{timeOffset} ? $seek->{timeOffset} : 0;
	$song->startOffset($start) if $start;

	${*$self}{song}  = $song;
	${*$self}{start} = $start;

	my ($account_id) = parse_url($song->track->url);
	my $acc = $deps{accounts} && $deps{accounts}->get($account_id // '');
	${*$self}{bitrate} = (($acc && $acc->{quality}) || 320) * 1000;

	# re-fetches the URL if it went stale (e.g. seek after a long pause)
	_playback_url($song, sub {
		my ($pb) = @_;
		return if ${*$self}{closed};
		${*$self}{pipeline} = Plugins::Music247e::Stream::Pipeline->new(
			http => $deps{http}, timer => $deps{timer}, url => $pb, start_time => $start,
			refresh => sub { _refresh_url($song, @_) },
		);
	}, sub {
		my ($err) = @_;
		$log->error("Cannot open stream: $err");
		${*$self}{failed} = 1;
	});

	return $self;
}

sub bitrate { ${*{$_[0]}}{bitrate} }

sub close {
	my ($self) = @_;
	${*$self}{closed} = 1;
	if (my $p = delete ${*$self}{pipeline}) { $p->close }
	delete ${*$self}{song};
}

sub DESTROY { $_[0]->close }

sub sysread {
	my $self = $_[0];
	my $max  = $_[2] || 32768;

	return 0 if ${*$self}{closed} || ${*$self}{failed};

	my $p = ${*$self}{pipeline};
	if ($p) {
		my $data = $p->read($max);
		if (!defined $data) {
			$log->error('Stream error: ' . ($p->error =~ s/\?\S*//gr)) if defined $p->error;
			return 0;
		}
		if (length $data) {
			if (!${*$self}{offset_set} && defined $p->start_offset) {
				${*$self}{offset_set} = 1;
				my $song = ${*$self}{song};
				$song->startOffset($p->start_offset) if $song && ${*$self}{start};
			}
			$_[1] = $data;
			return length $data;
		}
	}

	$! = EWOULDBLOCK;
	return undef;
}

sub _fetch_meta {
	my ($class, $url, $client, $done) = @_;
	my ($account_id, $track_id) = parse_url($url) or return;
	return if $META{$url} || $PENDING{$url};
	my ($api) = _api($account_id);
	return unless $api;
	$PENDING{$url} = 1;
	$api->query(Plugins::Music247e::Queries::TRACK, { id => $track_id }, sub {
		my ($data) = @_;
		delete $PENDING{$url};
		my $obj = eval { $data->{catalog}{track} };
		my $item = Plugins::Music247e::Parser->track($obj, $account_id) or return;
		$class->cache_tracks([$item]);
		$done->() if $done;
		Slim::Control::Request::notifyFromArray($client, ['newmetadata']) if $client;
	}, sub { delete $PENDING{$url}; $log->warn("Track metadata unavailable: $_[0]") });
}

sub getMetadataFor {
	my ($class, $client, $url) = @_;
	my $m = $META{$url // ''};
	unless ($m) {
		$class->_fetch_meta($url, $client);
		return { type => 'AAC' };
	}
	my ($account_id) = parse_url($url);
	my $acc = $deps{accounts} && $deps{accounts}->get($account_id // '');
	return {
		title    => $m->{title},
		artist   => $m->{artist},
		album    => $m->{album},
		cover    => $m->{cover},
		icon     => $m->{cover},
		duration => $m->{duration},
		type     => 'AAC',
		bitrate  => (($acc && $acc->{quality}) || 320) . 'k',
	};
}

sub getIcon {
	return Plugins::Music247e::Plugin->_pluginDataFor('icon');
}

1;
