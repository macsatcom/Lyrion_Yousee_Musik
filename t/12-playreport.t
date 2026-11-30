use strict; use warnings;
use Test::More;
use lib 'lib', 't/lib';
use Plugins::Music247e::PlayReport;

my $now = 1000;
my @sent;
my $R = Plugins::Music247e::PlayReport->new(
	clock  => sub { $now },
	report => sub { push @sent, [@_] },
);

my %t1 = (account => 'yousee-1', track_id => '11', url => 'https://p/1', duration => 200);
my %t2 = (account => 'yousee-1', track_id => '22', url => 'https://p/2', duration => 30);

$R->start('p1', \%t1);
$now += 50;
$R->start('p1', \%t2);
is_deeply \@sent, [[ 'yousee-1', { url => 'https://p/1', track_id => '11', seconds => 50, played_at_epoch => 1000 } ]], 'track change reports previous';

@sent = ();
$now += 100;
$R->stop('p1');
is $sent[0][1]{seconds}, 30, 'capped by duration';
is $sent[0][1]{played_at_epoch}, 1050, 'played_at = start';

@sent = ();
$R->stop('p1');
is scalar @sent, 0, 'stop twice reports once';

$R->start('p1', \%t1);
$now += 0.5;
$R->stop('p1');
is scalar @sent, 0, 'skip < 1 second';

# pauses are not counted
$R->start('p1', \%t1);
$now += 10;
$R->pause('p1');
$now += 1000;
$R->pause('p1');      # repeated pause is harmless
$R->resume('p1');
$now += 5;
$R->stop('p1');
is $sent[0][1]{seconds}, 15, 'paused time excluded';

# stop while paused
@sent = ();
$R->start('p1', \%t1);
$now += 7;
$R->pause('p1');
$now += 500;
$R->stop('p1');
is $sent[0][1]{seconds}, 7, 'stop while paused';

# players independent; unknown duration not capped
@sent = ();
$R->start('a', { %t1, duration => 0 });
$R->start('b', \%t2);
$now += 300;
$R->stop('a');
is_deeply [ map { $_->[1]{seconds} } @sent ], [300], 'only player a reported, uncapped';
$R->stop('b');
is $sent[1][1]{seconds}, 30;

# non-plugin track: start with undef just finishes previous
@sent = ();
$R->start('p1', \%t1);
$now += 20;
$R->start('p1', undef);
is $sent[0][1]{seconds}, 20, 'switch to foreign track reports';
$R->stop('p1');
is scalar @sent, 1, 'nothing tracked after foreign track';

# a dying report callback must not break tracking
{
	my $R2 = Plugins::Music247e::PlayReport->new(clock => sub { $now }, report => sub { die "boom\n" });
	$R2->start('x', \%t1); $now += 5;
	eval { $R2->stop('x') };
	is $@, '', 'report errors are contained';
}

done_testing;
