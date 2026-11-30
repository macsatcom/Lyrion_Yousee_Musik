package Plugins::Music247e::Menus;

# Builds OPML menus (hashes understood by LMS XMLBrowser). Independent of LMS:
# strings, client ids and the track metadata cache are injected.

use strict;
use warnings;

use Plugins::Music247e::Parser;
use Plugins::Music247e::Queries;
use Plugins::Music247e::Services;

use constant DASH => "\x{2014}";

sub new {
	my ($class, %a) = @_;
	die "accounts required\n" unless $a{accounts};
	return bless {
		accounts  => $a{accounts},
		string    => $a{string} || sub { $_[1] },
		client_id => $a{client_id} || sub { $_[0] },
		on_tracks => $a{on_tracks} || sub {},
	}, $class;
}

sub _s { my $self = shift; $self->{string}->(@_) }

sub _text { my ($name) = @_; return { items => [ { name => $name, type => 'text' } ] } }

sub top {
	my ($self, $client, $cb) = @_;
	my @accounts = $self->{accounts}->list;
	return $cb->(_text($self->_s($client, 'PLUGIN_MUSIC247E_ADD_ACCOUNT'))) unless @accounts;

	my @items;
	if (my $acc = $self->{accounts}->for_client($self->{client_id}->($client))) {
		my $id = $acc->{id};
		@items = (
			{ name => $self->_s($client, 'PLUGIN_MUSIC247E_SEARCH'), type => 'search',
			  url => sub { my ($c, $cb2, $args) = @_; $self->search($c, $cb2, $id, $args->{search}) } },
			$self->_link($client, 'PLUGIN_MUSIC247E_MY_PLAYLISTS', sub { $self->_list($_[0], $_[1], $id, 'FAV_PLAYLISTS', [qw(me playlists combinedPlaylists)], 'playlists') }),
			$self->_link($client, 'PLUGIN_MUSIC247E_MY_ALBUMS',    sub { $self->_list($_[0], $_[1], $id, 'FAV_ALBUMS',    [qw(me favorites albums)],          'albums') }),
			$self->_link($client, 'PLUGIN_MUSIC247E_MY_ARTISTS',   sub { $self->_list($_[0], $_[1], $id, 'FAV_ARTISTS',   [qw(me favorites artists)],         'artists') }),
			$self->_link($client, 'PLUGIN_MUSIC247E_MY_TRACKS',    sub { $self->_list($_[0], $_[1], $id, 'FAV_TRACKS',    [qw(me favorites tracks)],          'tracks') }),
		);
	}
	push @items, $self->_link($client, 'PLUGIN_MUSIC247E_SELECT_ACCOUNT', sub { $self->select_account(@_) })
		if @accounts > 1;
	$cb->({ items => \@items });
}

sub _link {
	my ($self, $client, $token, $code) = @_;
	return { name => $self->_s($client, $token), type => 'link', url => $code };
}

sub account_label {
	my ($acc) = @_;
	my $svc = Plugins::Music247e::Services::get($acc->{service});
	return ($svc ? $svc->{name} : $acc->{service}) . ' ' . DASH . ' ' . ($acc->{username} // '');
}

sub select_account {
	my ($self, $client, $cb) = @_;
	my $cid = $self->{client_id}->($client);
	my $cur = $self->{accounts}->for_client($cid);
	my @items = map {
		my $acc = $_;
		{
			name => account_label($acc) . ($cur && $cur->{id} eq $acc->{id} ? ' *' : ''),
			type => 'link',
			url  => sub {
				my ($c, $cb2) = @_;
				$self->{accounts}->set_for_client($self->{client_id}->($c), $acc->{id});
				$cb2->({ items => [ {
					name => $self->_s($c, 'PLUGIN_MUSIC247E_ACCOUNT_SELECTED', account_label($acc)),
					type => 'text', showBriefly => 1, nextWindow => 'grandparent',
				} ] });
			},
		}
	} $self->{accounts}->list;
	$cb->({ items => \@items });
}

sub _api {
	my ($self, $client, $id, $cb) = @_;
	my $s = eval { $self->{accounts}->session($id) };
	return $s->{api} if $s && $s->{api};
	my $why = $@ ? ($@ =~ s/\n$//r) : 'Account not found';
	$cb->(_text($why));
	return undef;
}

sub _err { my ($cb) = @_; return sub { $cb->(_text($_[0] // 'Unknown error')) } }

sub _done {
	my ($self, $client, $cb, $items) = @_;
	return $cb->(_text($self->_s($client, 'PLUGIN_MUSIC247E_NO_ITEMS'))) unless @$items;
	$cb->({ items => $items });
}

# Turn parser output of a given kind into browsable items
sub _items {
	my ($self, $client, $id, $kind, $objs, %o) = @_;
	if ($kind eq 'tracks') {
		my $tracks = Plugins::Music247e::Parser->tracks($objs, $id);
		if (my $p = $o{parent}) {
			for (@$tracks) {
				$_->{album} //= $p->{album} if defined $p->{album};
				$_->{image} //= $p->{image} if defined $p->{image};
				$_->{artist} //= $p->{artist} if defined $p->{artist};
				$_->{line2} = $_->{artist} if !length($_->{line2} // '') && defined $_->{artist};
			}
		}
		$self->{on_tracks}->($tracks);
		return $tracks unless $o{play_all} && @$tracks;
		return [ { name => $self->_s($client, 'PLUGIN_MUSIC247E_PLAY_ALL'), type => 'playlist', items => [ @$tracks ] }, @$tracks ];
	}
	if ($kind eq 'albums') {
		my $albums = Plugins::Music247e::Parser->albums($objs);
		for my $a (@$albums) {
			my %parent = (album => $a->{name}, image => $a->{image}, artist => $a->{artist});
			$a->{url} = sub { $self->_list($_[0], $_[1], $id, 'ALBUM_TRACKS', [qw(catalog album tracks)], 'tracks',
				vars => { id => $a->{_id} }, parent => \%parent, play_all => 1) };
		}
		return $albums;
	}
	if ($kind eq 'artists') {
		my $artists = Plugins::Music247e::Parser->artists($objs);
		for my $a (@$artists) {
			$a->{url} = sub { $self->artist($_[0], $_[1], $id, $a->{_id}) };
		}
		return $artists;
	}
	if ($kind eq 'playlists') {
		my $pls = Plugins::Music247e::Parser->playlists($objs);
		for my $p (@$pls) {
			$p->{url} = sub { $self->_list($_[0], $_[1], $id, 'PLAYLIST_TRACKS', [qw(playlists playlist tracks)], 'tracks',
				vars => { id => $p->{_id} }, play_all => 1) };
		}
		return $pls;
	}
	return [];
}

sub _list {
	my ($self, $client, $cb, $id, $query, $path, $kind, %o) = @_;
	my $api = $self->_api($client, $id, $cb) or return;
	$api->paginate(Plugins::Music247e::Queries->can($query)->(), $o{vars} || {}, $path, sub {
		my ($objs) = @_;
		$self->_done($client, $cb, $self->_items($client, $id, $kind, $objs, %o));
	}, _err($cb));
}

sub artist {
	my ($self, $client, $cb, $id, $artist_id) = @_;
	$cb->({ items => [
		$self->_link($client, 'PLUGIN_MUSIC247E_ALBUMS', sub {
			$self->_list($_[0], $_[1], $id, 'ARTIST_ALBUMS', [qw(catalog artist albums)], 'albums', vars => { id => $artist_id }) }),
		$self->_link($client, 'PLUGIN_MUSIC247E_POPULAR_TRACKS', sub {
			my ($c, $cb2) = @_;
			my $api = $self->_api($c, $id, $cb2) or return;
			$api->query(Plugins::Music247e::Queries::ARTIST_TOPTRACKS, { id => $artist_id }, sub {
				my ($data) = @_;
				my $t = eval { $data->{catalog}{artist}{tracks}{items} } || [];
				$self->_done($c, $cb2, $self->_items($c, $id, 'tracks', $t, play_all => 1));
			}, _err($cb2));
		}),
	] });
}

sub search {
	my ($self, $client, $cb, $id, $term) = @_;
	$term //= '';
	$term =~ s/^\s+|\s+$//g;
	return $cb->(_text($self->_s($client, 'PLUGIN_MUSIC247E_NO_ITEMS'))) unless length $term;
	my $api = $self->_api($client, $id, $cb) or return;
	$api->query(Plugins::Music247e::Queries::SEARCH, { criterion => $term, first => 50 }, sub {
		my ($data) = @_;
		my $res = ref $data->{search} eq 'HASH' ? $data->{search} : {};
		my @items;
		for ([tracks => 'PLUGIN_MUSIC247E_TRACKS'], [albums => 'PLUGIN_MUSIC247E_ALBUMS'],
		     [artists => 'PLUGIN_MUSIC247E_ARTISTS'], [playlists => 'PLUGIN_MUSIC247E_PLAYLISTS']) {
			my ($kind, $tok) = @$_;
			my $objs = ref $res->{$kind} eq 'HASH' && ref $res->{$kind}{items} eq 'ARRAY' ? $res->{$kind}{items} : [];
			my $list = $self->_items($client, $id, $kind, $objs);
			next unless @$list;
			push @items, { name => $self->_s($client, $tok), type => 'link', url => sub { $_[1]->({ items => $list }) } };
		}
		$self->_done($client, $cb, \@items);
	}, _err($cb));
}

1;
