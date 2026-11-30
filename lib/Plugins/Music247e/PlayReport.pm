package Plugins::Music247e::PlayReport;

# Tracks what each player is playing and reports the listened time
# (excluding pauses, capped at the track duration) when it changes or stops.

use strict;
use warnings;

sub new {
	my ($class, %a) = @_;
	die "report required\n" unless $a{report};
	return bless {
		clock   => $a{clock} || sub { time() },
		report  => $a{report},
		on_error => $a{on_error} || sub {},
		players => {},
	}, $class;
}

# $track: { account, track_id, url, duration } or undef for a non-plugin track
sub start {
	my ($self, $player, $track) = @_;
	$self->stop($player);
	return unless $track && defined $track->{track_id};
	$self->{players}{$player} = { %$track, started => $self->{clock}->(), paused_total => 0, paused_at => undef };
}

sub pause {
	my ($self, $player) = @_;
	my $p = $self->{players}{$player} or return;
	$p->{paused_at} //= $self->{clock}->();
}

sub resume {
	my ($self, $player) = @_;
	my $p = $self->{players}{$player} or return;
	return unless defined $p->{paused_at};
	$p->{paused_total} += $self->{clock}->() - $p->{paused_at};
	$p->{paused_at} = undef;
}

sub stop {
	my ($self, $player) = @_;
	my $p = delete $self->{players}{$player} or return;
	my $now = $self->{clock}->();
	my $end = defined $p->{paused_at} ? $p->{paused_at} : $now;
	my $secs = $end - $p->{started} - $p->{paused_total};
	$secs = $p->{duration} if $p->{duration} && $secs > $p->{duration};
	$secs = int $secs;
	return if $secs < 1;
	eval {
		$self->{report}->($p->{account}, {
			url             => $p->{url},
			track_id        => $p->{track_id},
			seconds         => $secs,
			played_at_epoch => $p->{started},
		});
		1;
	} or $self->{on_error}->($@);
}

1;
