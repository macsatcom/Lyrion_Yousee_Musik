package Plugins::Music247e::LibraryScan;

# Pure scan loop for the online-library importer. LMS calls are injected as
# callbacks; the API must be synchronous in the scanner (SyncHTTP).

use strict;
use warnings;
no warnings 'recursion';

use Plugins::Music247e::Library;
use Plugins::Music247e::Queries;
use Plugins::Music247e::Services;

use constant FP_PAGE => 50;

sub enabled_accounts {
	my ($list) = @_;
	return [ grep {
		ref $_ eq 'HASH' && defined $_->{id}
		&& Plugins::Music247e::Services::get($_->{service})
		&& (!defined $_->{library} || $_->{library})
	} @{ ref $list eq 'ARRAY' ? $list : [] } ];
}

# Never the username: it ends up in the database.
sub account_label {
	my ($acc, $n_enabled) = @_;
	return undef unless $n_enabled && $n_enabled > 1;
	my $svc = Plugins::Music247e::Services::get($acc->{service});
	return "$svc->{name} ($acc->{id})";
}

sub new {
	my ($class, %args) = @_;
	my $self = bless { %args }, $class;
	$self->{$_} ||= sub { } for qw(store_tracks add_artist clear_playlists store_playlist done_account progress log);
	return $self;
}

# Run an async-style call that must complete synchronously; dies on error.
sub _sync {
	my ($start) = @_;
	my ($done, $res, $err);
	$start->(sub { $done = 1; $res = $_[0] }, sub { $done = 1; $err = $_[0] // 'unknown error' });
	die "request did not complete\n" unless $done;
	die "$err\n" if defined $err;
	return $res;
}

sub _paginate {
	my ($api, $query, $vars, $path) = @_;
	my $gql = Plugins::Music247e::Queries->can($query)->();
	return _sync(sub { $api->paginate($gql, $vars, $path, @_) });
}

sub run {
	my ($self, $accounts) = @_;
	my %res = (failed => 0, errors => []);
	my $n = scalar @$accounts;

	for my $acc (@$accounts) {
		my $id = $acc->{id};
		my $ok = eval {
			my $api = $self->{api_for}->($acc) or die "no API session\n";
			my $label = account_label($acc, $n);
			my $partial = 0;

			unless ($self->{playlists_only}) {
				$self->_albums($api, $acc, $label, \$partial);
				$self->_artists($api, $acc);
			}
			unless ($self->{ignore_playlists}) {
				my $pls = _paginate($api, 'FAV_PLAYLISTS', {}, [qw(me playlists combinedPlaylists)]);
				$self->_playlists($api, $acc, $label, $pls, \$partial);
			}
			die "some items failed\n" if $partial;

			my $fp = _sync(sub { fetch_fingerprint($api, @_) });
			$self->{done_account}->($id, $fp);
			1;
		};
		next if $ok;
		my $err = $@ // 'unknown error';
		$err =~ s/\s+$//;
		$res{failed}++;
		push @{ $res{errors} }, "$id: $err";
		$self->{log}->(error => "Library import for $id failed: " . _clean($err));
	}
	return \%res;
}

sub _clean {
	my ($e) = @_;
	$e = '' unless defined $e;
	($e) = split /\r?\n/, $e, 2;
	$e = '' unless defined $e;
	$e =~ s/\?\S*//g;
	return length $e > 200 ? substr($e, 0, 200) : $e;
}

sub _item_error {
	my ($self, $partial, $what, $err) = @_;
	$err =~ s/\s+$//;
	$$partial++;
	$self->{log}->(error => "Library import: $what failed: " . _clean($err));
}

sub _albums {
	my ($self, $api, $acc, $label, $partial) = @_;
	$self->{progress}->(albums => $acc->{id});
	my $albums = _paginate($api, 'FAV_ALBUMS', {}, [qw(me favorites albums)]);
	for my $alb (@$albums) {
		next unless ref $alb eq 'HASH' && defined $alb->{id};
		my $tracks = eval { _paginate($api, 'ALBUM_TRACKS', { id => "$alb->{id}" }, [qw(catalog album tracks)]) };
		unless ($tracks) { $self->_item_error($partial, "album $alb->{id}", $@); next }
		my $rows = Plugins::Music247e::Library::album_tracks($acc->{service}, $acc->{id}, $alb, $tracks);
		$self->_skipped($tracks, $rows);
		$self->{store_tracks}->($rows, $label) if @$rows;
	}
}

sub _artists {
	my ($self, $api, $acc) = @_;
	$self->{progress}->(artists => $acc->{id});
	my $artists = _paginate($api, 'FAV_ARTISTS', {}, [qw(me favorites artists)]);
	for my $a (@$artists) {
		my $row = Plugins::Music247e::Library::artist($acc->{service}, $a) or next;
		$self->{add_artist}->($row);
	}
}

sub _playlists {
	my ($self, $api, $acc, $label, $pls, $partial) = @_;
	$self->{progress}->(playlists => $acc->{id});
	my $svc = Plugins::Music247e::Services::get($acc->{service});
	my @store;
	for my $obj (@$pls) {
		my $pl = Plugins::Music247e::Library::playlist($acc->{service}, $acc->{id}, $obj) or next;
		my $tracks = eval { _paginate($api, 'LIB_PLAYLIST_TRACKS', { id => "$obj->{id}" }, [qw(playlists playlist tracks)]) };
		unless ($tracks) { $self->_item_error($partial, "playlist $obj->{id}", $@); next }
		my $rows = Plugins::Music247e::Library::playlist_tracks($acc->{service}, $acc->{id}, $tracks);
		$self->_skipped($tracks, $rows);
		my @urls = map { $_->{url} } @$rows;
		$self->{store_tracks}->($rows, $label) if @$rows;
		$pl->{title} = "$svc->{name}: " . ($pl->{title} // '');
		push @store, [ $pl, \@urls ];
	}
	# a failed account keeps its previous playlists
	die "some playlists failed\n" if $$partial;
	$self->{clear_playlists}->($acc->{id});
	$self->{store_playlist}->(@$_) for @store;
}

sub _skipped {
	my ($self, $tracks, $rows) = @_;
	my $n = scalar(@$tracks) - scalar(@$rows);
	$self->{log}->(info => "Skipped $n unavailable tracks") if $n > 0;
}

my @FP_LISTS = (
	[ albums    => 'FAV_ALBUMS',    [qw(me favorites albums)] ],
	[ artists   => 'FAV_ARTISTS',   [qw(me favorites artists)] ],
	[ playlists => 'FAV_PLAYLISTS', [qw(me playlists combinedPlaylists)] ],
);

# Library state: totalCount + ids of the first page of albums, artists, playlists.
sub fetch_fingerprint {
	my ($api, $cb_ok, $cb_err) = @_;
	my %in;
	my @todo = @FP_LISTS;
	my $next;
	$next = sub {
		my $item = shift @todo;
		unless ($item) { undef $next; return $cb_ok->(Plugins::Music247e::Library::fingerprint(\%in)) }
		my ($key, $query, $path) = @$item;
		$api->query(Plugins::Music247e::Queries->can($query)->(), { first => FP_PAGE }, sub {
			my $node = $_[0];
			$node = ref $node eq 'HASH' ? $node->{$_} : undef for @$path;
			unless (ref $node eq 'HASH') { undef $next; return $cb_err->("Missing GraphQL page path: $key") }
			$in{"${key}_total"} = $node->{totalCount};
			$in{$key} = [ map { $_->{id} } grep { ref $_ eq 'HASH' && defined $_->{id} } @{ ref $node->{items} eq 'ARRAY' ? $node->{items} : [] } ];
			$next->();
		}, sub { undef $next; $cb_err->(@_) });
	};
	$next->();
}

# Remove all imported items only when something was imported before (never on a fresh setup).
sub should_purge {
	my ($cached_key) = @_;
	return defined $cached_key && length $cached_key ? 1 : 0;
}

sub removed_accounts {
	my ($cached_key, $accounts) = @_;
	my %now = map { $_->{id} => 1 } @$accounts;
	return grep { length && !$now{$_} } split /,/, $cached_key // '';
}

sub accounts_key { join(',', sort map { $_->{id} } @{ $_[0] }) }

# cb->(1) when a rescan is needed, cb->(0) when up to date or on error.
sub needs_update {
	my (%a) = @_;
	my $cb = $a{cb};
	my $accounts = $a{accounts};
	my $cached = $a{cached_accounts} // '';
	return $cb->(1) if accounts_key($accounts) ne $cached;
	my @todo = @$accounts;
	my $next;
	$next = sub {
		my $acc = shift @todo;
		unless ($acc) { undef $next; return $cb->(0) }
		my $api = eval { $a{api_for}->($acc) };
		unless ($api) { undef $next; return $cb->(0) }
		fetch_fingerprint($api, sub {
			my ($fp) = @_;
			my $old = $a{cached_fp}->($acc->{id});
			if (!defined $old || $old ne $fp) { undef $next; return $cb->(1) }
			$next->();
		}, sub { undef $next; $cb->(0) });
	};
	$next->();
}

1;
