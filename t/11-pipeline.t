use strict; use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/lib", "$FindBin::Bin/../lib";
use FakeHTTP;
use Plugins::Music247e::Stream::Pipeline;
use Plugins::Music247e::Stream::AES;
use Plugins::Music247e::Stream::TS;

sub slurp { open my $f, '<:raw', "$FindBin::Bin/fixtures/$_[0]" or die "$_[0]: $!"; local $/; <$f> }
my $B = 'https://cdn.example.com/x/';
my $ts = Plugins::Music247e::Stream::TS->new;
my $one = $ts->feed(slurp('seg_plain.ts'));
ok(length $one, 'reference ADTS');

sub routes {
	my %r = (
		"GET ${B}media.m3u8" => { code => 200, body => slurp('media.m3u8') },
		"GET ${B}key.bin"    => { code => 200, body => slurp('key.bin') },
		map { ("GET ${B}seg_enc_$_.bin" => { code => 200, body => slurp("seg_enc_$_.bin") }) } 0 .. 3,
	);
	return \%r;
}

# fake timer: queue, run by drive()
my @q;
my $timer = sub { my ($s, $cb) = @_; push @q, $cb };

# read until undef, running timers when ''
sub drain {
	my ($p, $max) = @_;
	my ($out, $guard) = ('', 0);
	while ($guard++ < 100000) {
		my $d = $p->read($max // 4096);
		if (!defined $d) { return $out }
		if (length $d) { $out .= $d; next }
		return $out . '<<STALL>>' unless @q;
		(shift @q)->();
	}
	die 'runaway';
}

# full playback, slice size respected
{
	@q = ();
	my @sizes;
	no warnings 'redefine';
	my $orig = \&Plugins::Music247e::Stream::AES::decrypt_cbc;
	local *Plugins::Music247e::Stream::AES::decrypt_cbc = sub { push @sizes, length $_[2]; goto &$orig };
	my $http = FakeHTTP->new(routes => routes());
	my $p = Plugins::Music247e::Stream::Pipeline->new(http => $http, timer => $timer, url => "${B}media.m3u8", start_time => 0, slice => 4096);
	is($p->read(100), '', 'EWOULDBLOCK before any work') ;
	my $out = drain($p);
	is($out, $one x 4, 'full playback output');
	is($p->error, undef, 'no error');
	is($p->start_offset, 0, 'start offset 0');
	ok((grep { $_ > 4096 } @sizes) == 0, 'no decrypt call above slice') or diag "@sizes";
	ok(@sizes >= 4 * 3, 'work was actually sliced') or diag scalar @sizes;
	is(scalar(grep { m{key\.bin} } map { $_->{url} } @{ $http->calls }), 1, 'key fetched once');
}

# default slice is 64 KB cap
{
	@q = ();
	my @sizes;
	no warnings 'redefine';
	my $orig = \&Plugins::Music247e::Stream::AES::decrypt_cbc;
	local *Plugins::Music247e::Stream::AES::decrypt_cbc = sub { push @sizes, length $_[2]; goto &$orig };
	my $p = Plugins::Music247e::Stream::Pipeline->new(http => FakeHTTP->new(routes => routes()), timer => $timer, url => "${B}media.m3u8");
	is(drain($p), $one x 4, 'defaults');
	ok((grep { $_ > 65536 } @sizes) == 0, 'default slice <= 65536');
}

# start_time inside segment 3 (4-s segments: 0-4,4-8,8-12 ... start 9 => third segment, index 2)
{
	@q = ();
	my $http = FakeHTTP->new(routes => routes());
	my $p = Plugins::Music247e::Stream::Pipeline->new(http => $http, timer => $timer, url => "${B}media.m3u8", start_time => 9);
	is(drain($p), $one x 2, 'two segments left');
	is($p->start_offset, 8, 'start offset is segment start');
	my @segs = map { m{(seg_enc_\d)} ? $1 : () } map { $_->{url} } @{ $http->calls };
	is_deeply(\@segs, [qw(seg_enc_2 seg_enc_3)], 'started at containing segment');
}

# prefetch bounded
{
	@q = ();
	my $http = FakeHTTP->new(routes => routes());
	my $p = Plugins::Music247e::Stream::Pipeline->new(http => $http, timer => $timer, url => "${B}media.m3u8");
	my @n;
	push @n, scalar grep { m{seg_enc} } map { $_->{url} } @{ $http->calls };
	cmp_ok($n[0], '<=', 2, 'at most 2 segments fetched ahead before any decryption');
}

# 404 -> retry once then end (after first segment delivered)
{
	@q = ();
	my $r = routes(); $r->{"GET ${B}seg_enc_1.bin"} = { code => 404, body => 'nope' };
	my $http = FakeHTTP->new(routes => $r);
	my $p = Plugins::Music247e::Stream::Pipeline->new(http => $http, timer => $timer, url => "${B}media.m3u8");
	my $out = drain($p);
	is($out, $one, 'only first segment delivered');
	is($p->read(10), undef, 'undef at end');
	like($p->error, qr/404/, 'error text');
	is(scalar(grep { m{seg_enc_1} } map { $_->{url} } @{ $http->calls }), 2, 'retried once');
}

# retry succeeds on second attempt
{
	@q = ();
	my $n = 0; my $r = routes();
	my $fake = FakeHTTP->new(routes => $r);
	my $http = bless { f => $fake }, 'FlakyHTTP';
	package FlakyHTTP { sub request { my ($s, $req, $cb) = @_;
		if ($req->{url} =~ /seg_enc_2/ && !$s->{failed}++) { return $cb->({ code => 503, headers => {}, body => '' }) }
		$s->{f}->request($req, $cb) } }
	my $p = Plugins::Music247e::Stream::Pipeline->new(http => $http, timer => $timer, url => "${B}media.m3u8");
	is(drain($p), $one x 4, 'recovered after one failure');
}

# bad playlist / master playlist -> error
{
	@q = ();
	my $http = FakeHTTP->new(routes => { "GET ${B}media.m3u8" => { code => 200, body => "#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\nv.m3u8\n" } });
	my $p = Plugins::Music247e::Stream::Pipeline->new(http => $http, timer => $timer, url => "${B}media.m3u8");
	is($p->read(10), undef, 'undef after fatal error');
	like($p->error, qr/Unsupported stream/, 'error text');
}

# corrupt padding -> error
{
	@q = ();
	my $r = routes(); my $bad = slurp('seg_enc_0.bin'); substr($bad, -1) ^= "\x01"; $r->{"GET ${B}seg_enc_0.bin"}{body} = $bad;
	my $p = Plugins::Music247e::Stream::Pipeline->new(http => FakeHTTP->new(routes => $r), timer => $timer, url => "${B}media.m3u8");
	drain($p);
	ok(defined $p->error, 'decrypt failure reported');
}

# small max reads
{
	@q = ();
	my $p = Plugins::Music247e::Stream::Pipeline->new(http => FakeHTTP->new(routes => routes()), timer => $timer, url => "${B}media.m3u8");
	is(drain($p, 7), $one x 4, 'tiny reads reassemble');
}

# close: drops buffers, ignores late callbacks, releases references
{
	@q = ();
	my @pending;
	my $http = bless { f => FakeHTTP->new(routes => routes()), p => \@pending }, 'DeferredHTTP';
	package DeferredHTTP { sub request { my ($s, $req, $cb) = @_; push @{ $s->{p} }, [$req, $cb] }
		sub flush { my ($s) = @_; while (my $x = shift @{ $s->{p} }) { $s->{f}->request(@$x) } } }
	my $p = Plugins::Music247e::Stream::Pipeline->new(http => $http, timer => $timer, url => "${B}media.m3u8");
	$http->flush;                       # playlist + key arrive
	(shift @q)->() while @q && !@pending;
	ok(@pending, 'segment request in flight');
	$p->close;
	ok($p->closed, 'closed flag');
	is($p->read(100), undef, 'read after close is undef');
	my $queued = @q;
	$http->flush;                       # late segment response
	ok(@q == $queued, 'late HTTP callback ignored (no decrypt scheduled)');
	is($p->read(100), undef, 'still nothing');
	ok(!$p->{http} && !$p->{timer} && !$p->{aes} && !length($p->{out}), 'references and buffers released');
	$p->close;
	pass('close is idempotent');
}

# close while a timer slice is pending
{
	@q = ();
	my $p = Plugins::Music247e::Stream::Pipeline->new(http => FakeHTTP->new(routes => routes()), timer => $timer, url => "${B}media.m3u8");
	ok(@q, 'slice timer queued');
	$p->close;
	(shift @q)->() while @q;
	is($p->read(100), undef, 'timer after close does nothing');
}

# playback URL expiry: segments 403 on old URL, refresh continues seamlessly
{
	my $B2 = 'https://cdn.example.com/y/';
	my $r = routes();
	$r->{"GET ${B}seg_enc_$_.bin"} = { code => 403, body => '' } for 2, 3;
	$r->{"GET ${B2}$_"} = $r->{"GET ${B}$_"} for qw(media.m3u8 key.bin);
	$r->{"GET ${B2}seg_enc_$_.bin"} = { code => 200, body => slurp("seg_enc_$_.bin") } for 0 .. 3;
	my (@codes, $http);
	my $mk = sub {
		my ($new) = @_;
		@q = (); @codes = ();
		$http = FakeHTTP->new(routes => $r);
		Plugins::Music247e::Stream::Pipeline->new(http => $http, timer => $timer, url => "${B}media.m3u8",
			refresh => sub { push @codes, $_[0]; $_[1]->($new) });
	};
	my $p = $mk->("${B2}media.m3u8");
	is(drain($p), $one x 4, 'continued after refresh: no gaps, no duplicates');
	is($p->error, undef, 'no error after successful refresh');
	is_deeply(\@codes, [403], 'refresh asked once with status');
	my @segs = map { m{/(\w)/seg_enc_(\d)} ? "$1$2" : () } map { $_->{url} } @{ $http->calls };
	is_deeply([grep { /^y/ } @segs], ['y2', 'y3'], 'only remaining segments fetched from new URL');

	$p = $mk->(undef);
	is(drain($p), $one x 2, 'refresh declined: already fetched audio drains');
	like($p->error, qr/HTTP 403/, 'error kept');
	unlike($p->error, qr/\?/, 'no query string in error');

	$r->{"GET ${B2}seg_enc_$_.bin"} = { code => 403, body => '' } for 2, 3;
	$p = $mk->("${B2}media.m3u8");
	is(drain($p), $one x 2, 'second failure right after refresh ends cleanly');
	is(scalar @codes, 1, 'only one refresh attempt per failure');
}

# error messages never contain query strings
{
	@q = ();
	my $p = Plugins::Music247e::Stream::Pipeline->new(http => FakeHTTP->new(routes => {}), timer => $timer, url => "${B}media.m3u8?sig=SECRET");
	is($p->read(1), undef, 'playlist failure');
	unlike($p->error, qr/SECRET/, 'signed query stripped');
}
done_testing;
