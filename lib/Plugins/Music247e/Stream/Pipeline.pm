package Plugins::Music247e::Stream::Pipeline;

# Async HLS -> ADTS pipeline. Fetches the media playlist and key, downloads
# segments (2 ahead), decrypts in slices driven by an injected timer, demuxes
# MPEG-TS and buffers ADTS output for read().

use strict;
use warnings;

use Plugins::Music247e::Stream::AES;
use Plugins::Music247e::Stream::HLS;
use Plugins::Music247e::Stream::TS;

use constant PREFETCH => 2;

sub new {
	my ($class, %a) = @_;
	for my $k (qw(http timer url)) { die "$k required\n" unless $a{$k} }
	my $self = bless {
		http       => $a{http},
		timer      => $a{timer},
		url        => $a{url},
		start_time => $a{start_time} // 0,
		slice      => ($a{slice} // 65536),
		state      => 'playlist',
		segs       => [],
		inflight   => 0,
		ready      => [],
		job        => undef,
		timer_set  => 0,
		out        => '',
		seg_out    => 0,
		done       => 0,
		error      => undef,
		start_offset => undef,
		refresh    => $a{refresh},
		refreshing => 0,
		refresh_used => 0,
	}, $class;
	$self->{slice} = 16 if $self->{slice} < 16;
	$self->{slice} -= $self->{slice} % 16;
	$self->_get($self->{url}, sub { $self->_on_playlist(@_) });
	return $self;
}

sub error        { $_[0]{error} }

sub _safe { my ($u) = @_; $u //= ''; $u =~ s/\?.*//s; $u }
sub closed       { $_[0]{closed} }

# Stop all work: drop buffers, ignore late HTTP/timer callbacks, release references.
sub close {
	my ($self) = @_;
	return if $self->{closed};
	$self->{closed} = 1;
	$self->{done}   = 1;
	$self->{out}    = '';
	$self->{segs}   = [];
	$self->{ready}  = [];
	delete @{$self}{qw(job http timer aes ts explicit_iv refresh)};
}
sub start_offset { $_[0]{start_offset} }

sub read {
	my ($self, $max) = @_;
	return undef if $self->{closed};
	if (length $self->{out}) {
		my $chunk = substr($self->{out}, 0, $max, '');
		$self->_pump;
		return $chunk;
	}
	return undef if $self->{done};
	return '';
}

sub _fail {
	my ($self, $msg) = @_;
	$self->{error} //= $msg;
	$self->{done} = 1;
	$self->{ready} = [];
	$self->{job} = undef;
}

sub _get {
	my ($self, $url, $cb) = @_;
	my $tries = 0;
	my $go; $go = sub {
		return undef $go if $self->{closed};
		$self->{http}->request({ method => 'GET', url => $url, headers => {}, body => undef }, sub {
			my ($res) = @_;
			return undef $go if $self->{closed};
			if (($res->{code} // 0) == 200) { undef $go; $cb->($res->{body}); return }
			if ($tries++ < 1) { $go->(); return }
			undef $go;
			$cb->(undef, "HTTP " . ($res->{code} // '?') . " fetching " . _safe($url), $res->{code});
		});
	};
	$go->();
}

sub _on_playlist {
	my ($self, $body, $err) = @_;
	return $self->_fail($err) if defined $err;
	my $pl = eval { Plugins::Music247e::Stream::HLS::parse_media($body, $self->{url}) };
	return $self->_fail($@ =~ s/\n$//r) unless $pl;

	my ($t, $idx) = (0, undef);
	my @s = @{ $pl->{segments} };
	for my $i (0 .. $#s) {
		if ($self->{start_time} < $t + $s[$i]{duration}) { $idx = $i; last }
		$t += $s[$i]{duration};
	}
	if (!defined $idx) { $self->{done} = 1; return }   # start beyond end
	$self->{start_offset} = $t;
	$self->{segs} = [ @s[$idx .. $#s] ];
	$self->{explicit_iv} = $pl->{iv};
	$self->{ts} = Plugins::Music247e::Stream::TS->new;

	if (defined $pl->{key_uri}) {
		$self->_get($pl->{key_uri}, sub {
			my ($key, $kerr) = @_;
			return $self->_fail($kerr) if defined $kerr;
			my $aes = eval { Plugins::Music247e::Stream::AES->new($key) };
			return $self->_fail("Bad key: " . ($@ =~ s/\n$//r)) unless $aes;
			$self->{aes} = $aes;
			$self->{state} = 'run';
			$self->_pump;
		});
	}
	else {
		$self->{state} = 'run';
		$self->_pump;
	}
}

sub _pump {
	my ($self) = @_;
	return if $self->{closed};
	return if $self->{done} && !$self->{job};
	return unless $self->{state} eq 'run';
	return if $self->{pumping};
	local $self->{pumping} = 1;

	$self->_start_job;

	while (!$self->{done}
		&& @{ $self->{segs} }
		&& !$self->{inflight}
		&& !$self->{refreshing}
		&& @{ $self->{ready} } + ($self->{job} ? 1 : 0) < PREFETCH + 0
		&& length($self->{out}) <= PREFETCH * ($self->{seg_out} || 0)) {
		my $seg = shift @{ $self->{segs} };
		$self->{inflight} = 1;
		$self->_get($seg->{url}, sub {
			my ($body, $err, $code) = @_;
			$self->{inflight} = 0;
			if (defined $err && $self->{refresh} && !$self->{refresh_used}) {
				unshift @{ $self->{segs} }, $seg;
				return $self->_refresh($seg->{seq}, $code, $err);
			}
			if (defined $err) {
				# let already-fetched audio drain, then end
				$self->{error} //= $err;
				$self->{segs} = [];
				$self->_pump;
				return;
			}
			$self->{refresh_used} = 0;
			push @{ $self->{ready} }, { data => $body, seq => $seg->{seq}, aes => $self->{aes}, explicit_iv => $self->{explicit_iv} };
			$self->_pump;
		});
	}

	$self->_start_job;

	if (!$self->{done} && !$self->{refreshing} && !@{ $self->{segs} } && !$self->{inflight} && !$self->{job} && !@{ $self->{ready} }) {
		$self->{done} = 1;
	}
}

# Playback URL expired (or segment failed): ask for a fresh playlist URL once
# and continue from media sequence $seq. Already fetched segments keep their key.
sub _refresh {
	my ($self, $seq, $code, $err) = @_;
	$self->{refreshing}   = 1;
	$self->{refresh_used} = 1;
	my $give_up = sub {
		my ($why) = @_;
		return if $self->{closed};
		$self->{refreshing} = 0;
		$self->{error} //= $why // $err;
		$self->{segs} = [];
		$self->_pump;
	};
	$self->{refresh}->($code, sub {
		my ($url) = @_;
		return if $self->{closed};
		return $give_up->() unless $url;
		$self->_get($url, sub {
			my ($body, $perr) = @_;
			return $give_up->($perr) if defined $perr;
			my $pl = eval { Plugins::Music247e::Stream::HLS::parse_media($body, $url) };
			return $give_up->('Refreshed playlist invalid') unless $pl;
			my @rest = grep { $_->{seq} >= $seq } @{ $pl->{segments} };
			my $cont = sub {
				my ($aes) = @_;
				$self->{url} = $url;
				$self->{aes} = $aes;
				$self->{explicit_iv} = $pl->{iv};
				$self->{segs} = \@rest;
				$self->{refreshing} = 0;
				$self->_pump;
			};
			return $cont->(undef) unless defined $pl->{key_uri};
			$self->_get($pl->{key_uri}, sub {
				my ($key, $kerr) = @_;
				return $give_up->($kerr) if defined $kerr;
				my $aes = eval { Plugins::Music247e::Stream::AES->new($key) };
				return $give_up->('Bad key after refresh') unless $aes;
				$cont->($aes);
			});
		});
	});
}

sub _start_job {
	my ($self) = @_;
	if (!$self->{job} && @{ $self->{ready} }) {
		my $seg = shift @{ $self->{ready} };
		my $iv = $seg->{explicit_iv} // pack(q(N4), 0, 0, 0, $seg->{seq});
		$self->{job} = { data => $seg->{data}, pos => 0, iv => $iv, out_len => 0, aes => $seg->{aes} };
	}
	if ($self->{job} && !$self->{timer_set}) {
		$self->{timer_set} = 1;
		$self->{timer}->(0, sub { return if $self->{closed}; $self->{timer_set} = 0; $self->_slice });
	}
}

sub _slice {
	my ($self) = @_;
	my $job = $self->{job} or return;
	my $left = length($job->{data}) - $job->{pos};
	my $n = $left < $self->{slice} ? $left : $self->{slice};
	my $chunk = substr($job->{data}, $job->{pos}, $n);
	$job->{pos} += $n;
	my $final = $job->{pos} >= length $job->{data};

	my $plain;
	if ($job->{aes}) {
		if ($n % 16 || !$n) { return $self->_fail("Segment length not a multiple of 16") }
		$plain = $job->{aes}->decrypt_cbc($job->{iv}, $chunk);
		$job->{iv} = substr($chunk, -16);
		if ($final) {
			$plain = eval { Plugins::Music247e::Stream::AES::strip_pkcs7($plain) };
			return $self->_fail("Segment decrypt failed: " . ($@ =~ s/\n$//r)) unless defined $plain;
		}
	}
	else { $plain = $chunk }

	my $adts = $self->{ts}->feed($plain);
	$self->{out} .= $adts;
	$job->{out_len} += length $adts;
	if ($final) {
		$self->{seg_out} = $job->{out_len};
		$self->{job} = undef;
	}
	$self->_pump;
}

1;
