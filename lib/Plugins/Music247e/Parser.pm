package Plugins::Music247e::Parser;

use strict;
use warnings;

use constant VARIOUS_ARTISTS_ID => '1776';
use constant VARIOUS_ARTISTS_NAME => 'Various Artists';
use constant DASH => "\x{2014}";

sub _artist_name {
	my ($a) = @_;
	return undef unless ref $a eq 'HASH';
	return VARIOUS_ARTISTS_NAME if defined $a->{id} && "$a->{id}" eq VARIOUS_ARTISTS_ID;
	return $a->{title};
}

sub _available {
	my ($v) = @_;
	return 1 unless defined $v;
	return $v ? 1 : 0;
}

sub _image {
	my ($item, $obj) = @_;
	$item->{image} = $obj->{cover} if defined $obj->{cover} && length $obj->{cover};
}

sub track {
	my ($class, $obj, $account_id) = @_;
	return undef unless ref $obj eq 'HASH' && defined $obj->{id};
	return undef unless _available($obj->{availableToStream});

	my $artist = _artist_name($obj->{artist});
	my $album = ref $obj->{album} eq 'HASH' ? $obj->{album}{title} : undef;
	my $url = "music247e://$account_id/$obj->{id}";

	my @l2 = grep { defined && length } ($artist, $album);
	my $item = {
		name => $obj->{title},
		line1 => $obj->{title},
		line2 => join(' ' . DASH . ' ', @l2),
		duration => int($obj->{duration} || 0),
		url => $url,
		play => $url,
		type => 'audio',
	};
	$item->{artist} = $artist if defined $artist;
	$item->{album} = $album if defined $album;
	_image($item, $obj);
	return $item;
}

sub tracks {
	my ($class, $objs, $account_id) = @_;
	return [ grep { defined } map { $class->track($_, $account_id) } @{ $objs || [] } ];
}

sub album {
	my ($class, $obj) = @_;
	return undef unless ref $obj eq 'HASH' && defined $obj->{id};
	my $artist = _artist_name($obj->{artist});
	my $item = {
		name => $obj->{title},
		line1 => $obj->{title},
		type => 'playlist',
		_id => "$obj->{id}",
		_kind => 'album',
	};
	$item->{line2} = $artist if defined $artist;
	$item->{artist} = $artist if defined $artist;
	$item->{year} = $1 if defined $obj->{releaseDate} && $obj->{releaseDate} =~ /^(\d{4})/;
	_image($item, $obj);
	return $item;
}

sub albums {
	my ($class, $objs) = @_;
	return [ grep { defined } map { $class->album($_) } @{ $objs || [] } ];
}

sub artist {
	my ($class, $obj) = @_;
	return undef unless ref $obj eq 'HASH' && defined $obj->{id};
	my $item = {
		name => _artist_name($obj),
		type => 'link',
		_id => "$obj->{id}",
		_kind => 'artist',
	};
	_image($item, $obj);
	return $item;
}

sub artists {
	my ($class, $objs) = @_;
	return [ grep { defined } map { $class->artist($_) } @{ $objs || [] } ];
}

sub playlist {
	my ($class, $obj) = @_;
	return undef unless ref $obj eq 'HASH' && defined $obj->{id};
	my $item = {
		name => $obj->{title},
		type => 'playlist',
		_id => "$obj->{id}",
		_kind => 'playlist',
	};
	$item->{description} = $obj->{description} if defined $obj->{description} && length $obj->{description};
	_image($item, $obj);
	return $item;
}

sub playlists {
	my ($class, $objs) = @_;
	return [ grep { defined } map { $class->playlist($_) } @{ $objs || [] } ];
}

1;
