package Plugins::Music247e::Stream::HLS;

# Minimal HLS media playlist parser (AES-128 / unencrypted, MPEG-TS segments).

use strict;
use warnings;

sub resolve {
	my ($base, $uri) = @_;
	return $uri if $uri =~ m{^[a-z][a-z0-9+.-]*://}i;
	my ($origin, $path) = $base =~ m{^([a-z][a-z0-9+.-]*://[^/?#]*)([^?#]*)}i or return $uri;
	my ($scheme) = $origin =~ m{^([a-z][a-z0-9+.-]*:)}i;
	return "$scheme$uri" if $uri =~ m{^//};
	return "$origin$uri" if $uri =~ m{^/};
	$path =~ s{[^/]*$}{};
	$path = "/" unless length $path;
	my @out;
	for my $seg (split m{/}, "$path$uri", -1) {
		if ($seg eq "..") { pop @out if @out > 1 }
		elsif ($seg ne ".") { push @out, $seg }
	}
	return $origin . join("/", @out);
}

sub _attrs {
	my ($s) = @_;
	my %a;
	while ($s =~ /([A-Z0-9-]+)=("([^"]*)"|[^,]*)/g) {
		$a{$1} = defined $3 ? $3 : $2;
	}
	return \%a;
}

sub parse_media {
	my ($text, $base) = @_;
	my (%r, @segs);
	my $seq = 0;
	my ($key_uri, $iv, $duration, $total) = (undef, undef, undef, 0);
	my $seq_set;

	for my $line (split /\r?\n/, $text) {
		$line =~ s/^\s+|\s+$//g;
		next unless length $line;
		if ($line =~ /^#EXT-X-STREAM-INF/) { die "Unsupported stream: master playlist\n" }
		if ($line =~ /^#EXT-X-MAP/) { die "Unsupported stream: EXT-X-MAP (fMP4)\n" }
		if ($line =~ /^#EXT-X-MEDIA-SEQUENCE:\s*(\d+)/) { $seq = $1; $seq_set = $1; next }
		if ($line =~ /^#EXT-X-KEY:(.*)$/) {
			my $a = _attrs($1);
			my $m = $a->{METHOD} // '';
			if ($m eq 'NONE') { ($key_uri, $iv) = (undef, undef); next }
			die "Unsupported stream: key method $m\n" unless $m eq 'AES-128';
			die "Unsupported stream: key without URI\n" unless defined $a->{URI};
			$key_uri = resolve($base, $a->{URI});
			$iv = undef;
			if (defined $a->{IV}) {
				(my $h = $a->{IV}) =~ s/^0[xX]//;
				die "Unsupported stream: bad IV\n" unless $h =~ /^[0-9a-fA-F]{1,32}$/;
				$iv = pack 'H32', ('0' x (32 - length $h)) . $h;
			}
			next;
		}
		if ($line =~ /^#EXTINF:\s*([0-9.]+)/) { $duration = $1 + 0; next }
		next if $line =~ /^#/;
		push @segs, { url => resolve($base, $line), duration => $duration // 0, seq => $seq + @segs };
		$total += $duration // 0;
		$duration = undef;
	}
	return {
		key_uri => $key_uri, iv => $iv, seq => $seq,
		segments => \@segs, total_duration => $total,
	};
}

1;
