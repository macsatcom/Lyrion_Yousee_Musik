package Plugins::Music247e::Stream::TS;

# Streaming MPEG-TS demuxer: extracts the AAC (stream type 0x0F) elementary
# stream, which in HLS is already ADTS-framed.

use strict;
use warnings;

sub new {
	my ($class) = @_;
	return bless { buf => '', pmt_pid => undef, audio_pid => undef }, $class;
}

sub audio_pid { $_[0]{audio_pid} }

sub feed {
	my ($self, $bytes) = @_;
	my $buf = $self->{buf} . $bytes;
	my $len = length $buf;
	my $pos = 0;
	my $out = '';

	while ($pos + 188 <= $len) {
		if (vec($buf, $pos, 8) == 0x47 && ($pos + 188 == $len || vec($buf, $pos + 188, 8) == 0x47)) {
			$out .= $self->_packet(substr($buf, $pos, 188));
			$pos += 188;
		}
		else {
			$pos++;
		}
	}

	$self->{buf} = substr($buf, $pos);
	return $out;
}

sub _packet {
	my ($self, $pk) = @_;
	my ($b1, $b2, $b3) = unpack 'x1C3', $pk;
	my $pusi = $b1 & 0x40;
	my $pid  = (($b1 & 0x1f) << 8) | $b2;
	my $afc  = ($b3 >> 4) & 3;
	return '' unless $afc & 1;

	my $off = 4;
	$off += 1 + ord(substr($pk, 4, 1)) if $afc & 2;
	return '' if $off >= 188;
	my $pay = substr($pk, $off);

	if ($pid == 0) {
		return '' if defined $self->{pmt_pid} || !$pusi;
		my $s = substr($pay, 1 + ord $pay);
		return '' if length($s) < 12;
		my $slen = unpack('n', substr($s, 1, 2)) & 0xfff;
		my $j = 8;
		while ($j + 4 <= 3 + $slen - 4 && $j + 4 <= length $s) {
			my ($prog, $p) = unpack 'nn', substr($s, $j, 4);
			if ($prog != 0) { $self->{pmt_pid} = $p & 0x1fff; last }
			$j += 4;
		}
		return '';
	}

	if (defined $self->{pmt_pid} && $pid == $self->{pmt_pid}) {
		return '' if defined $self->{audio_pid} || !$pusi;
		my $s = substr($pay, 1 + ord $pay);
		return '' if length($s) < 12;
		my $slen = unpack('n', substr($s, 1, 2)) & 0xfff;
		my $pil  = unpack('n', substr($s, 10, 2)) & 0xfff;
		my $j = 12 + $pil;
		while ($j + 5 <= 3 + $slen - 4 && $j + 5 <= length $s) {
			my $st  = ord substr($s, $j, 1);
			my $ep  = unpack('n', substr($s, $j + 1, 2)) & 0x1fff;
			my $eil = unpack('n', substr($s, $j + 3, 2)) & 0xfff;
			if ($st == 0x0f) { $self->{audio_pid} = $ep; last }
			$j += 5 + $eil;
		}
		return '';
	}

	return '' unless defined $self->{audio_pid} && $pid == $self->{audio_pid};
	if ($pusi) {
		return '' if length($pay) < 9;
		my $skip = 9 + ord substr($pay, 8, 1);
		return '' if $skip >= length $pay;
		$pay = substr($pay, $skip);
	}
	return $pay;
}

1;
