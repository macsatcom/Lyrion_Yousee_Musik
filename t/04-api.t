use strict; use warnings; use utf8;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/lib", "$FindBin::Bin/../lib";
use JSON::PP ();
use MIME::Base64 ();
use Encode ();
use Plugins::Music247e::API;
use Plugins::Music247e::Queries;
use Plugins::Music247e::Token;

my $J = JSON::PP->new->utf8->canonical;

package FakeAuth { 
	sub new { bless { inv => 0, gets => 0 }, shift }
	sub get_token { my ($s, $ok) = @_; $s->{gets}++; $ok->(Plugins::Music247e::Token->new('ExpiresOn=9999999999&t=abc')) }
	sub invalidate { $_[0]{inv}++ }
}
package SeqHTTP {
	# responses: arrayref of {code, body}/coderef($req)
	sub new { bless { q => $_[1], calls => [] }, $_[0] }
	sub request { my ($s, $req, $cb) = @_; push @{$s->{calls}}, $req; my $r = shift @{$s->{q}} or die 'no more responses';
		$r = $r->($req) if ref $r eq 'CODE'; $cb->({ code => $r->{code}, headers => {}, body => $r->{body} // '' }) }
}
package main;

sub ok_res { +{ code => 200, body => $J->encode({ data => $_[0] }) } }
sub mk {
	my ($resp, %o) = @_;
	my $http = SeqHTTP->new($resp);
	my $auth = FakeAuth->new;
	my @delays; my $now = $o{now} // 100;
	my $api = Plugins::Music247e::API->new(http => $http, auth => $auth, endpoint => 'https://x/graphql', locale => 'da',
		clock => sub { $now },
		timer => sub { my ($s, $cb) = @_; push @delays, $s; $now += $s; $cb->() });
	return ($api, $http, $auth, \@delays);
}
sub run { my ($api, $m, @a) = @_; my ($r, $e); $api->$m(@a, sub { $r = shift }, sub { $e = shift }); ($r, $e) }

eval { Plugins::Music247e::API->new(http => 1, auth => 1, endpoint => 'x') };
like($@, qr/timer/, 'timer required');

# request shape + UTF-8
{
	my ($api, $http) = mk([ok_res({ a => "Æble Ø" })]);
	my ($d, $e) = run($api, 'query', 'query Q { a }', { criterion => "Søren Østergaard" });
	is($d->{a}, "Æble Ø", 'response decoded as characters');
	my $c = $http->{calls}[0];
	is($c->{method}, 'POST', 'POST');
	is($c->{url}, 'https://x/graphql', 'url');
	is($c->{headers}{Authorization}, 'Bearer ExpiresOn=9999999999&t=abc', 'bearer');
	is($c->{headers}{'Accept-Language'}, 'da', 'accept-language');
	ok(!utf8::is_utf8($c->{body}), 'body is bytes');
	my $dec = $J->decode($c->{body});
	is($dec->{query}, 'query Q { a }', 'query');
	is($dec->{variables}{criterion}, "Søren Østergaard", 'bytes round-trip');
	like($c->{body}, qr/S\xc3\xb8ren \xc3\x98stergaard/, 'ø/Ø as UTF-8');
}

# 401 retry
{
	my ($api, $http, $auth) = mk([{ code => 401 }, ok_res({ ok => 1 })]);
	my ($d, $e) = run($api, 'query', 'q', {});
	is($d->{ok}, 1, 'retry succeeded'); is($auth->{inv}, 1, 'invalidated'); is(scalar @{$http->{calls}}, 2, 'two requests');
	($api, $http, $auth) = mk([{ code => 401 }, { code => 403 }, ok_res({})]);
	($d, $e) = run($api, 'query', 'q', {});
	ok(!$d && $e, 'second 401/403 -> error'); is(scalar @{$http->{calls}}, 2, 'only one retry');
}
# 429, 5xx, errors
{
	my ($api) = mk([{ code => 429 }]);
	my (undef, $e) = run($api, 'query', 'q', {});
	like($e, qr/rate limit/i, 'http 429');
	($api) = mk([{ code => 503 }]);
	(undef, $e) = run($api, 'query', 'q', {});
	like($e, qr/503/, '5xx');
	($api) = mk([{ code => 200, body => $J->encode({ errors => [{ message => 'Boom' }, { message => 'Two' }] }) }]);
	(undef, $e) = run($api, 'query', 'q', {});
	like($e, qr/Boom/, 'graphql error'); unlike($e, qr/Two/, 'first only');
	($api) = mk([{ code => 200, body => 'not json' }]);
	(undef, $e) = run($api, 'query', 'q', {});
	ok($e, 'invalid json errors');
}

# pagination
sub page { my ($ids, $next, $cur) = @_; ok_res({ me => { favorites => { artists => { items => [map { { id => $_ } } @$ids], pageInfo => { hasNextPage => $next ? JSON::PP::true : JSON::PP::false, endCursor => $cur } } } } }) }
my @path = qw(me favorites artists);
{
	my ($api, $http) = mk([page([1,2], 1, 'c1'), page([3], 1, 'c2'), page([4], 0, 'c3')]);
	my ($r, $e) = run($api, 'paginate', 'q', { imageSize => 512 }, \@path);
	is_deeply([map { $_->{id} } @$r], [1,2,3,4], 'all pages');
	my @v = map { $J->decode($_->{body})->{variables} } @{$http->{calls}};
	is($v[0]{first}, 50, 'first=50'); is($v[0]{after}, undef, 'no after'); is($v[1]{after}, 'c1', 'after c1'); is($v[2]{after}, 'c2', 'after c2');
	is($v[0]{imageSize}, 512, 'vars kept');
}
{
	my ($api, $http) = mk([page([1], 1, 'c1'), page([2], 1, 'c1'), page([3], 0, 'x')]);
	my ($r) = run($api, 'paginate', 'q', {}, \@path);
	is_deeply([map { $_->{id} } @$r], [1,2], 'stops on repeated cursor'); is(scalar @{$http->{calls}}, 2, 'two calls');
	($api, $http) = mk([page([1], 1, undef), page([2], 0, 'x')]);
	($r) = run($api, 'paginate', 'q', {}, \@path);
	is_deeply([map { $_->{id} } @$r], [1], 'stops on missing cursor');
	($api, $http) = mk([page([1,2], 1, 'a'), page([3,4], 1, 'b'), page([5], 0, 'c')]);
	$r = undef; $api->paginate('q', {}, \@path, sub { $r = shift }, sub { die @_ }, max_items => 3);
	is_deeply([map { $_->{id} } @$r], [1,2,3], 'max_items truncates'); is(scalar @{$http->{calls}}, 2, 'stops fetching at max');
	($api) = mk([page([1], 0, 'a')]);
	my (undef, $e) = run($api, 'paginate', 'q', {}, [qw(me nope)]);
	like($e, qr/page path/, 'bad path errors');
	my $n = 0;
	($api, $http) = mk([ map { my $i = $_; sub { page([$i], 1, "c$i") } } 1..1005 ]);
	($r) = run($api, 'paginate', 'q', {}, \@path);
	is(scalar @$r, 1000, '1000 page cap');
}

# throttle
{
	my ($api, $http, undef, $delays) = mk([ map { ok_res({ n => $_ }) } 1..9 ], now => 100);
	run($api, 'query', 'q', {}) for 1..4;
	is(scalar @$delays, 0, '4 requests not delayed');
	my ($d) = run($api, 'query', 'q', {});
	is($d->{n}, 5, '5th still delivered');
	is(scalar @$delays, 1, '5th delayed'); is($delays->[0], 1, 'by one second');
	is(scalar @{$http->{calls}}, 5, 'none dropped');
}

# playback_url / report
{
	my ($api, $http) = mk([ok_res({ playback => { full => 'https://h/a.m3u8' } }), ok_res({ playback => { full => undef } })]);
	my ($u) = run($api, 'playback_url', 42, 320);
	is($u, 'https://h/a.m3u8', 'url');
	my $v = $J->decode($http->{calls}[0]{body})->{variables};
	is($v->{quality}, 'KBPS_320', 'quality'); is($v->{id}, '42', 'id');
	my (undef, $e) = run($api, 'playback_url', 43, 192);
	ok($e, 'unavailable errors');
}
{
	my ($api, $http) = mk([ok_res({ reportPlayback => { ok => JSON::PP::true } })]);
	my ($r, $e); $api->report_playback({ url => 'https://h/a', track_id => '77', seconds => 12.7, played_at_epoch => 1700000000 }, sub { $r = shift });
	my $rep = $J->decode($http->{calls}[0]{body})->{variables}{report};
	is($rep->{playbackContext}, MIME::Base64::encode_base64('catalog:track;77', ''), 'context');
	is($rep->{playedSeconds}, 12, 'int seconds'); is($rep->{playedAt}, '2023-11-14T22:13:20Z', 'ISO UTC');
	is($rep->{playbackUrl}, 'https://h/a', 'url');
	like($http->{calls}[0]{body}, qr/reportPlayback/, 'mutation');
	my $called = 0;
	$api->report_playback({ url => 'u', track_id => 1, seconds => 0.5 }, sub { $called++ });
	is($called, 1, 'cb called'); is(scalar @{$http->{calls}}, 1, 'no request under 1s');
}

# queries
for my $n (qw(SEARCH ARTIST ARTIST_ALBUMS ARTIST_TOPTRACKS ALBUM ALBUM_TRACKS TRACK PLAYLIST PLAYLIST_TRACKS FAV_ARTISTS FAV_ALBUMS FAV_TRACKS FAV_PLAYLISTS PLAYBACK REPORT_PLAYBACK)) {
	my $q = Plugins::Music247e::Queries->can($n)->();
	ok($q =~ /^(query|mutation) /, "$n defined");
}
my $s = Plugins::Music247e::Queries::SEARCH;
like($s, qr/tracks\(first/); like($s, qr/albums\(first/); like($s, qr/playlists\(first/); like($s, qr/artists\(first/);
unlike($s, qr/_SECTION/, 'search placeholders replaced');

done_testing;
