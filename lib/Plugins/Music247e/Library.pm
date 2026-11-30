package Plugins::Music247e::Library;

use strict;
use warnings;
use Plugins::Music247e::Services;

use constant VARIOUS_ARTISTS_ID => '1776';
use constant VARIOUS_ARTISTS_NAME => 'Various Artists';

sub _artist_name {
	my ($a) = @_;
	return undef unless ref $a eq 'HASH';
	return VARIOUS_ARTISTS_NAME if defined $a->{id} && "$a->{id}" eq VARIOUS_ARTISTS_ID;
	return $a->{title};
}

sub _available {
	my ($v) = @_;
	return defined $v ? ($v ? 1 : 0) : 1;
}

sub _releasetype {
	my ($t) = @_;
	return undef unless defined $t && length $t;
	$t = lc $t;
	return $t eq 'regular' ? 'album' : $t;
}

sub _extid {
	my ($service, $kind, $id) = @_;
	return "music247e:$service:$kind:$id";
}

sub _row {
	my ($service, $account_id, $track, $album, $album_artist) = @_;
	my $svc = Plugins::Music247e::Services::get($service);
	my $url = "music247e://$account_id/$track->{id}";
	my $artist = _artist_name($track->{artist});
	my $aa = defined $album_artist ? $album_artist : $artist;
	my $year = (defined $album->{releaseDate} && $album->{releaseDate} =~ /^(\d{4})/) ? $1 : undef;
	my $cover = $track->{cover};
	$cover = $album->{cover} unless defined $cover && length $cover;
	return {
		url => $url,
		EXTID => $url,
		TITLE => $track->{title},
		ARTIST => $aa,
		ARTIST_EXTID => (ref $track->{artist} eq 'HASH' && defined $track->{artist}{id})
			? _extid($service, 'artist', $track->{artist}{id}) : undef,
		TRACKARTIST => $artist,
		ALBUM => $album->{title},
		ALBUM_EXTID => defined $album->{id} ? _extid($service, 'album', $album->{id}) : undef,
		SECS => int($track->{duration} || 0),
		YEAR => $year,
		COVER => $cover,
		AUDIO => 1,
		COMPILATION => ($album->{_va} ? 1 : undef),
		RELEASETYPE => _releasetype($album->{type}),
		CONTENT_TYPE => 'aac',
		GENRE => $svc ? $svc->{name} : undef,
	};
}

sub album_tracks {
	my ($service, $account_id, $album, $tracks) = @_;
	my $aa = ref $album->{artist} eq 'HASH' ? $album->{artist} : undef;
	my $va = $aa && defined $aa->{id} && "$aa->{id}" eq VARIOUS_ARTISTS_ID;
	my %alb = (%$album, _va => $va);
	my $aname = _artist_name($aa);
	my (@out, $n);
	for my $t (@{ $tracks || [] }) {
		next unless ref $t eq 'HASH' && defined $t->{id};
		$n++;
		next unless _available($t->{availableToStream});
		my $row = _row($service, $account_id, $t, \%alb, $aname);
		$row->{TRACKNUM} = $n;
		if ($aa && defined $aa->{id}) {
			$row->{ARTIST_EXTID} = _extid($service, 'artist', $aa->{id});
		}
		push @out, $row;
	}
	return \@out;
}

sub playlist_tracks {
	my ($service, $account_id, $tracks) = @_;
	my @out;
	for my $t (@{ $tracks || [] }) {
		next unless ref $t eq 'HASH' && defined $t->{id};
		next unless _available($t->{availableToStream});
		my $album = ref $t->{album} eq 'HASH' ? $t->{album} : {};
		push @out, _row($service, $account_id, $t, $album, undef);
	}
	return \@out;
}

sub artist {
	my ($service, $obj) = @_;
	return undef unless ref $obj eq 'HASH' && defined $obj->{id};
	return {
		name => _artist_name($obj),
		extid => _extid($service, 'artist', $obj->{id}),
		image => $obj->{cover},
	};
}

sub playlist {
	my ($service, $account_id, $obj) = @_;
	return undef unless ref $obj eq 'HASH' && defined $obj->{id};
	return {
		url => "music247e-playlist://$account_id/$obj->{id}",
		title => $obj->{title},
		cover => $obj->{cover},
		extid => _extid($service, 'playlist', $obj->{id}),
	};
}

sub fingerprint {
	my ($in) = @_;
	my @parts;
	for my $k (sort keys %{ $in || {} }) {
		my $v = $in->{$k};
		$v = join(',', sort map { "$_" } @$v) if ref $v eq 'ARRAY';
		push @parts, "$k=" . (defined $v ? $v : '');
	}
	return join(';', @parts);
}

1;
