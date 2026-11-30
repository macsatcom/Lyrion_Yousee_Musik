use strict; use warnings;
use Test::More;
use lib 'lib', 't/lib';
use Plugins::Music247e::Menus;
use Plugins::Music247e::Queries;

package FakeAPI {
	sub new { my ($c, %r) = @_; bless { r => \%r, calls => [] }, $c }
	sub _resp { my ($s, $gql) = @_; for my $k (keys %{ $s->{r} }) { return $s->{r}{$k} if $gql eq Plugins::Music247e::Queries->can($k)->() } return { error => 'unexpected query' } }
	sub query { my ($s, $gql, $v, $ok, $err) = @_; push @{ $s->{calls} }, [$gql, $v]; my $r = $s->_resp($gql); $r->{error} ? $err->($r->{error}) : $ok->($r->{data}) }
	sub paginate { my ($s, $gql, $v, $path, $ok, $err) = @_; push @{ $s->{calls} }, [$gql, $v, $path]; my $r = $s->_resp($gql); return $err->($r->{error}) if $r->{error}; my $n = $r->{data}; $n = $n->{$_} for @$path; $ok->($n->{items}) }
}
package FakeAccounts {
	sub new { my ($c, %a) = @_; bless { list => $a{list} || [], sel => $a{sel}, api => $a{api}, set => [] }, $c }
	sub list { @{ $_[0]{list} } }
	sub get { my ($s, $id) = @_; (grep { $_->{id} eq $id } @{ $s->{list} })[0] }
	sub for_client { my $s = shift; return $s->get($s->{sel}) if $s->{sel}; @{ $s->{list} } == 1 ? $s->{list}[0] : undef }
	sub set_for_client { my ($s, $c, $id) = @_; push @{ $s->{set} }, [$c, $id]; $s->{sel} = $id }
	sub session { my ($s, $id) = @_; $s->get($id) ? { api => $s->{api} } : undef }
}
package main;

my @cached;
sub menus {
	my ($accounts) = @_;
	Plugins::Music247e::Menus->new(
		accounts  => $accounts,
		string    => sub { my ($client, $tok, @a) = @_; join ' ', $tok, @a },
		on_tracks => sub { push @cached, @{ $_[0] } },
	);
}
sub run { my ($code, @args) = @_; my $res; $code->('c1', sub { $res = shift }, @args); return $res }
sub names { [ map { $_->{name} } @{ $_[0]{items} } ] }

my $Y = { id => 'yousee-1', service => 'yousee', username => 'anna' };
my $T = { id => 'telmore-1', service => 'telmore', username => 'bo' };

my $ARTIST = { id => 7, title => 'Kim Larsen', cover => 'https://img/a.jpg' };
my $TRACK  = { id => 99, title => 'Joanna', duration => 201, artist => $ARTIST, album => { id => 5, title => 'Midt om natten' }, cover => 'https://img/t.jpg' };
my $ALBUM  = { id => 5, title => 'Midt om natten', artist => $ARTIST, releaseDate => '1983-01-01' };
my $PL     = { id => 'pl1', title => 'Mix' };
my $page   = sub { { items => [@_], pageInfo => { hasNextPage => 0 } } };

my $api = FakeAPI->new(
	FAV_PLAYLISTS   => { data => { me => { playlists => { combinedPlaylists => $page->($PL) } } } },
	FAV_ALBUMS      => { data => { me => { favorites => { albums => $page->($ALBUM) } } } },
	FAV_ARTISTS     => { data => { me => { favorites => { artists => $page->() } } } },
	FAV_TRACKS      => { error => 'GraphQL error: nope' },
	SEARCH          => { data => { search => { tracks => { items => [$TRACK] }, albums => { items => [$ALBUM] }, artists => { items => [$ARTIST] }, playlists => { items => [] } } } },
	ARTIST_ALBUMS   => { data => { catalog => { artist => { albums => $page->($ALBUM) } } } },
	ARTIST_TOPTRACKS => { data => { catalog => { artist => { tracks => { items => [$TRACK] } } } } },
	ALBUM_TRACKS    => { data => { catalog => { album => { tracks => $page->({ %$TRACK, album => undef }) } } } },
	PLAYLIST_TRACKS => { data => { playlists => { playlist => { tracks => $page->() } } } },
);

# no account
{
	my $m = menus(FakeAccounts->new(api => $api));
	my $r = run(sub { $m->top(@_) });
	is_deeply names($r), ['PLUGIN_MUSIC247E_ADD_ACCOUNT'], 'no account -> hint only';
	is $r->{items}[0]{type}, 'text';
}

# one account: main menu, no account selector
my $m = menus(FakeAccounts->new(list => [$Y], api => $api));
my $top = run(sub { $m->top(@_) });
is_deeply names($top), [qw(PLUGIN_MUSIC247E_SEARCH PLUGIN_MUSIC247E_MY_PLAYLISTS PLUGIN_MUSIC247E_MY_ALBUMS PLUGIN_MUSIC247E_MY_ARTISTS PLUGIN_MUSIC247E_MY_TRACKS)], 'single account menu';
is $top->{items}[0]{type}, 'search', 'search item';
my %by = map { $_->{name} => $_ } @{ $top->{items} };

# list, empty, error
my $pls = run($by{PLUGIN_MUSIC247E_MY_PLAYLISTS}{url});
is_deeply names($pls), ['Mix'], 'playlists listed';
is run($by{PLUGIN_MUSIC247E_MY_ARTISTS}{url})->{items}[0]{name}, 'PLUGIN_MUSIC247E_NO_ITEMS', 'empty list -> No items';
my $err = run($by{PLUGIN_MUSIC247E_MY_TRACKS}{url});
is_deeply names($err), ['GraphQL error: nope'], 'error -> error text';
is $err->{items}[0]{type}, 'text';

# empty playlist
is run($pls->{items}[0]{url})->{items}[0]{name}, 'PLUGIN_MUSIC247E_NO_ITEMS', 'empty playlist';

# album -> Play all + tracks with account in url
my $albums = run($by{PLUGIN_MUSIC247E_MY_ALBUMS}{url});
my $album = $albums->{items}[0];
is $album->{name}, 'Midt om natten';
my $at = run($album->{url});
is_deeply names($at), ['PLUGIN_MUSIC247E_PLAY_ALL', 'Joanna'], 'album tracks with Play all';
is $at->{items}[0]{type}, 'playlist';
is scalar @{ $at->{items}[0]{items} }, 1, 'Play all carries the tracks';
is $at->{items}[1]{url}, 'music247e://yousee-1/99', 'track url';
is $at->{items}[1]{album}, 'Midt om natten', 'album title filled from parent';
ok((grep { $_->{url} eq 'music247e://yousee-1/99' } @cached), 'tracks handed to cache');

# search
my $s = run($top->{items}[0]{url}, { search => 'Kim Larsen' });
is_deeply names($s), [qw(PLUGIN_MUSIC247E_TRACKS PLUGIN_MUSIC247E_ALBUMS PLUGIN_MUSIC247E_ARTISTS)], 'search sections (empty omitted)';
my ($sq) = grep { $_->[0] eq Plugins::Music247e::Queries::SEARCH } @{ $api->{calls} };
is $sq->[1]{criterion}, 'Kim Larsen', 'criterion passed';
is_deeply names(run($s->{items}[0]{url})), ['Joanna'];

# artist -> Albums, Popular tracks
my $artist = run($s->{items}[2]{url})->{items}[0];
is $artist->{name}, 'Kim Larsen';
my $am = run($artist->{url});
is_deeply names($am), [qw(PLUGIN_MUSIC247E_ALBUMS PLUGIN_MUSIC247E_POPULAR_TRACKS)];
is_deeply names(run($am->{items}[0]{url})), ['Midt om natten'];
is_deeply names(run($am->{items}[1]{url})), ['PLUGIN_MUSIC247E_PLAY_ALL', 'Joanna'];

# empty search
{
	my $api2 = FakeAPI->new(SEARCH => { data => { search => {} } });
	my $m2 = menus(FakeAccounts->new(list => [$Y], api => $api2));
	my $t2 = run(sub { $m2->top(@_) });
	is_deeply names(run($t2->{items}[0]{url}, { search => 'zzz' })), ['PLUGIN_MUSIC247E_NO_ITEMS'];
}

# two accounts, none selected -> only selector
{
	my $acc = FakeAccounts->new(list => [$Y, $T], api => $api);
	my $m2 = menus($acc);
	my $t2 = run(sub { $m2->top(@_) });
	is_deeply names($t2), ['PLUGIN_MUSIC247E_SELECT_ACCOUNT'], 'ambiguous -> select account';
	my $sel = run($t2->{items}[0]{url});
	is scalar @{ $sel->{items} }, 2, 'both accounts offered';
	like $sel->{items}[1]{name}, qr/Telmore.*bo/, 'label has service and user';
	run($sel->{items}[1]{url});
	is_deeply $acc->{set}, [['c1', 'telmore-1']], 'selection stored for client';

	my $t3 = run(sub { $m2->top(@_) });
	is_deeply names($t3), [qw(PLUGIN_MUSIC247E_SEARCH PLUGIN_MUSIC247E_MY_PLAYLISTS PLUGIN_MUSIC247E_MY_ALBUMS PLUGIN_MUSIC247E_MY_ARTISTS PLUGIN_MUSIC247E_MY_TRACKS PLUGIN_MUSIC247E_SELECT_ACCOUNT)], 'two accounts -> full menu + selector';
	like run(run($t3->{items}[1]{url})->{items}[0]{url})->{items}[0]{name}, qr/NO_ITEMS/;
}

# session failure -> error item
{
	my $acc = FakeAccounts->new(list => [$Y], api => $api);
	no warnings 'redefine';
	local *FakeAccounts::session = sub { undef };
	my $m2 = menus($acc);
	my $t2 = run(sub { $m2->top(@_) });
	my $r = run($t2->{items}[1]{url});
	is $r->{items}[0]{type}, 'text', 'missing session -> error item';
}

done_testing;
