use strict; use warnings; use utf8;
use Test::More;
use lib 'lib', 't/lib';
use Plugins::Music247e::LibraryScan;
use Plugins::Music247e::SyncHTTP;

# Fake API: synchronous query/paginate answering from per-query handlers.
package FakeAPI {
	sub new { my ($c, %a) = @_; bless { %a, calls => [] }, $c }
	sub _gql_name {
		my ($gql) = @_;
		for my $n (qw(FAV_ALBUMS FAV_ARTISTS FAV_PLAYLISTS ALBUM_TRACKS LIB_PLAYLIST_TRACKS)) {
			return $n if $gql eq Plugins::Music247e::Queries->can($n)->();
		}
		return 'OTHER';
	}
	sub paginate {
		my ($s, $gql, $vars, $path, $ok, $err) = @_;
		my $n = _gql_name($gql);
		push @{ $s->{calls} }, [ $n, $vars ];
		return $err->($s->{fail}) if $s->{fail};
		my $items = $s->{data}{$n};
		$items = $items->{ $vars->{id} } if ref $items eq 'HASH';
		$ok->([ @{ $items || [] } ]);
	}
	sub query {
		my ($s, $gql, $vars, $ok, $err) = @_;
		my $n = _gql_name($gql);
		push @{ $s->{calls} }, [ "Q:$n", $vars ];
		return $err->($s->{fail}) if $s->{fail};
		my $items = [ @{ $s->{data}{$n} || [] } ];
		my $total = scalar @$items;
		splice @$items, $vars->{first} if @$items > $vars->{first};
		my $node = { totalCount => $total, items => $items };
		my %path = (
			FAV_ALBUMS    => sub { { me => { favorites => { albums => $_[0] } } } },
			FAV_ARTISTS   => sub { { me => { favorites => { artists => $_[0] } } } },
			FAV_PLAYLISTS => sub { { me => { playlists => { combinedPlaylists => $_[0] } } } },
		);
		$ok->($path{$n}->($node));
	}
}
package main;

sub track { my ($id, %o) = @_; { id => $id, title => "T$id", duration => 100, artist => { id => 9, title => 'Art' }, %o } }

my %data_ok = (
	FAV_ALBUMS => [ { id => 'A1', title => 'Alb', releaseDate => '2001-01-01', type => 'REGULAR', cover => 'c', artist => { id => 9, title => 'Art' } } ],
	ALBUM_TRACKS => { A1 => [ track(1), track(2) ] },
	FAV_ARTISTS => [ { id => 9, title => 'Art', cover => 'ac' } ],
	FAV_PLAYLISTS => [ { id => 'P1', title => 'Mix', cover => 'pc' } ],
	LIB_PLAYLIST_TRACKS => { P1 => [ map { track($_, album => { id => "AL$_", title => "Al$_" }) } 1..120 ] },
);

sub make_scan {
	my (%o) = @_;
	my %got = (tracks => [], artists => [], playlists => [], clear => [], done => {}, log => []);
	my $scan = Plugins::Music247e::LibraryScan->new(
		api_for          => $o{api_for},
		ignore_playlists => $o{ignore_playlists},
		playlists_only   => $o{playlists_only},
		store_tracks     => sub { my ($rows, $label) = @_; push @{ $got{tracks} }, [ [ map { $_->{url} } @$rows ], $label ]; delete $_->{url} for @$rows },
		add_artist       => sub { push @{ $got{artists} }, $_[0] },
		clear_playlists  => sub { push @{ $got{clear} }, $_[0] },
		store_playlist   => sub { push @{ $got{playlists} }, [ @_ ] },
		done_account     => sub { $got{done}{ $_[0] } = $_[1] },
		progress         => sub { },
		log              => sub { push @{ $got{log} }, [ @_ ] },
	);
	return ($scan, \%got);
}

# account selection
my @accs = (
	{ id => 'yousee-1', service => 'yousee' },
	{ id => 'yousee-2', service => 'yousee', library => 0 },
	{ id => 'telmore-1', service => 'telmore', library => 1 },
	{ id => 'bogus-1', service => 'bogus' },
);
my $en = Plugins::Music247e::LibraryScan::enabled_accounts(\@accs);
is_deeply [ map { $_->{id} } @$en ], [qw(yousee-1 telmore-1)], 'library=>0 and unknown service skipped';
is Plugins::Music247e::LibraryScan::enabled_accounts(undef)->[0], undef, 'no accounts';
is Plugins::Music247e::LibraryScan::account_label($en->[0], 1), undef, 'no label for single account';
is Plugins::Music247e::LibraryScan::account_label($en->[1], 2), 'Telmore Musik (telmore-1)', 'label uses service + id, no username';

# first account fails login, second still imported
{
	my %apis = (
		'yousee-1'  => FakeAPI->new(fail => 'Login failed: bad credentials', data => {}),
		'telmore-1' => FakeAPI->new(data => \%data_ok),
	);
	my ($scan, $got) = make_scan(api_for => sub { $apis{ $_[0]{id} } });
	my $res = $scan->run($en);
	is $res->{failed}, 1, 'one account failed';
	like $res->{errors}[0], qr/^yousee-1: Login failed/, 'error collected';
	my @labels = map { $_->[1] } @{ $got->{tracks} };
	is $labels[0], 'Telmore Musik (telmore-1)', 'second account label';
	is_deeply $got->{tracks}[0][0], [ 'music247e://telmore-1/1', 'music247e://telmore-1/2' ], 'album track rows of second account';
	is $got->{artists}[0]{extid}, 'music247e:telmore:artist:9', 'artist added';
	is_deeply $got->{clear}, ['telmore-1'], 'only the successful account\'s playlists cleared';
	my ($pl, $urls) = @{ $got->{playlists}[0] };
	is $pl->{title}, 'Telmore Musik: Mix', 'playlist title prefix';
	is $pl->{url}, 'music247e-playlist://telmore-1/P1';
	is_deeply $urls, [ map { "music247e://telmore-1/$_" } 1..120 ], '>50 playlist tracks in order, urls kept after store_tracks deletes them';
	ok !exists $got->{done}{'yousee-1'}, 'no fingerprint for failed account';
	ok defined $got->{done}{'telmore-1'}, 'fingerprint stored for ok account';
	ok scalar(grep { $_->[0] eq 'error' } @{ $got->{log} }), 'failure logged as error';
}

# logged errors are sanitized
{
	my %apis = ('yousee-1' => FakeAPI->new(fail => "boom https://x/y?sig=SECRET\nsecond line", data => {}));
	my ($scan, $got) = make_scan(api_for => sub { $apis{ $_[0]{id} } });
	$scan->run([ $en->[0] ]);
	my $logged = join "\n", map { $_->[1] } @{ $got->{log} };
	ok length $logged, 'something logged';
	unlike $logged, qr/SECRET/, 'no signed url query in log';
	unlike $logged, qr/second line/, 'only first line logged';
}

# ignorePlaylists
{
	my $api = FakeAPI->new(data => \%data_ok);
	my ($scan, $got) = make_scan(api_for => sub { $api }, ignore_playlists => 1);
	my $res = $scan->run([ $en->[0] ]);
	is $res->{failed}, 0;
	is_deeply $got->{clear}, [], 'playlists not cleared';
	is scalar @{ $got->{playlists} }, 0, 'no playlists';
	ok !grep({ $_->[0] =~ /^(?!Q:).*PLAYLIST/ } @{ $api->{calls} }), 'no playlist queries';
	is $got->{tracks}[0][1], undef, 'single account: no label';
}

# playlists only scan
{
	my $api = FakeAPI->new(data => \%data_ok);
	my ($scan, $got) = make_scan(api_for => sub { $api }, playlists_only => 1);
	$scan->run([ $en->[0] ]);
	ok !grep({ $_->[0] =~ /^(?!Q:).*(?:ALBUM|ARTIST)/ } @{ $api->{calls} }), 'no album/artist queries';
	is scalar @{ $got->{playlists} }, 1;
}

# api_for dying is isolated
{
	my ($scan, $got) = make_scan(api_for => sub { die "boom\n" });
	my $res = $scan->run([ $en->[0] ]);
	is $res->{failed}, 1; like $res->{errors}[0], qr/boom/;
}

# fingerprint + needs_update
{
	my $api = FakeAPI->new(data => \%data_ok);
	my ($fp, $err);
	Plugins::Music247e::LibraryScan::fetch_fingerprint($api, sub { $fp = shift }, sub { $err = shift });
	ok defined $fp && !$err, 'fingerprint';
	is_deeply [ map { $_->[1]{first} } @{ $api->{calls} } ], [50, 50, 50], 'first page of 50 only';

	my $check = sub {
		my (%o) = @_; my $r = 'none';
		Plugins::Music247e::LibraryScan::needs_update(
			accounts => [ $en->[0] ], api_for => sub { $o{api} || $api },
			cached_accounts => $o{ca}, cached_fp => sub { $o{fp} }, cb => sub { $r = shift },
		);
		$r;
	};
	is $check->(ca => 'yousee-1', fp => $fp), 0, 'unchanged';
	is $check->(ca => 'yousee-1', fp => 'x'), 1, 'changed fp';
	is $check->(ca => 'yousee-1', fp => undef), 1, 'never scanned';
	is $check->(ca => 'yousee-1,other', fp => $fp), 1, 'account set changed';
	is $check->(ca => 'yousee-1', fp => $fp, api => FakeAPI->new(fail => 'x')), 0, 'error -> 0';
	my $r;
	Plugins::Music247e::LibraryScan::needs_update(accounts => [], api_for => sub {}, cached_accounts => undef, cached_fp => sub {}, cb => sub { $r = shift });
	is $r, 0, 'no accounts, never scanned -> 0';
}

# cleanup decisions
{
	my $LS = 'Plugins::Music247e::LibraryScan';
	ok !$LS->can('should_purge')->(undef), 'fresh setup: no purge';
	ok !$LS->can('should_purge')->(''), 'nothing imported before: no purge';
	ok $LS->can('should_purge')->('yousee-1'), 'last account gone: purge';
	is_deeply [ $LS->can('removed_accounts')->('telmore-1,yousee-1', [ { id => 'yousee-1' } ]) ], ['telmore-1'], 'removed accounts';
	is_deeply [ $LS->can('removed_accounts')->(undef, [ { id => 'yousee-1' } ]) ], [], 'no cache: none removed';
}

# SyncHTTP with an injected user agent
{
	package FakeUA;
	sub new { bless { req => [] }, shift }
	sub request { my ($s, $r) = @_; push @{ $s->{req} }, $r; $s->{res} }
	package main;
	require HTTP::Response;
	my $ua = FakeUA->new;
	my $res = HTTP::Response->new(302, 'Found', [ Location => '/x', 'Set-Cookie' => 'a=1', 'Set-Cookie' => 'b=2' ], "\xff\x00");
	$ua->{res} = $res;
	my $h = Plugins::Music247e::SyncHTTP->new(ua => sub { $ua->{max} = $_[0]; $ua });
	my $got;
	my $ret = $h->request({ method => 'POST', url => 'https://x/y', headers => { 'Content-Type' => 'a/b' }, body => 'q=1', follow_redirects => 0 }, sub { $got = shift });
	is $got->{code}, 302, 'callback called before return';
	is $ua->{max}, 0, 'no redirects followed';
	is_deeply $got->{headers}{'set-cookie'}, ['a=1', 'b=2'], 'set-cookie collected';
	is $got->{headers}{location}, '/x';
	is $got->{body}, "\xff\x00", 'raw bytes';
	is $ua->{req}[0]->method, 'POST'; is $ua->{req}[0]->content, 'q=1'; is $ua->{req}[0]->header('Content-Type'), 'a/b';
	$h->request({ method => 'GET', url => 'https://x/', follow_redirects => 1 }, sub {});
	ok $ua->{max} > 0, 'redirects followed when asked';
	$ua->{res} = HTTP::Response->new(500, 'Can\'t connect', [ 'Client-Warning' => 'Internal response' ], 'err');
	$h->request({ method => 'GET', url => 'https://x/' }, sub { $got = shift });
	is $got->{code}, 599, 'transport error -> 599';
}

done_testing;
