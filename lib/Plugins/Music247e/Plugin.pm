package Plugins::Music247e::Plugin;

use strict;
use warnings;

use base qw(Slim::Plugin::OPMLBased);

use Time::HiRes ();

use Slim::Utils::Log;
use Slim::Utils::Prefs;
use Slim::Utils::Strings qw(cstring);
use Slim::Utils::Timers;
use Slim::Utils::Versions;

use Plugins::Music247e::Accounts;
use Plugins::Music247e::HTTP;
use Plugins::Music247e::Menus;
use Plugins::Music247e::PlayReport;
use Plugins::Music247e::PlaylistHandler;
use Plugins::Music247e::Prefs;
use Plugins::Music247e::ProtocolHandler;

use constant CAN_IMPORTER => (Slim::Utils::Versions->compareVersions($::VERSION, '8.0.0') >= 0);

my $log = Slim::Utils::Log->addLogCategory({
	category     => 'plugin.music247e',
	defaultLevel => 'WARN',
	description  => 'PLUGIN_MUSIC247E',
});

my ($accounts, $menus, $reporter);

sub timer {
	my ($secs, $cb) = @_;
	Slim::Utils::Timers::setTimer(undef, Time::HiRes::time() + ($secs || 0), sub { $cb->() });
}

sub initPlugin {
	my $class = shift;

	my $prefs = Plugins::Music247e::Prefs->new;
	$prefs->prefs->init({ accounts => [] });

	my $lang = lc(preferences('server')->get('language') || 'EN');
	my $http = Plugins::Music247e::HTTP->new;

	$accounts = Plugins::Music247e::Accounts->new(
		prefs  => $prefs,
		http   => $http,
		timer  => \&timer,
		locale => $lang eq 'da' ? 'da' : 'en',
	);

	Plugins::Music247e::ProtocolHandler->init(accounts => $accounts, http => $http, timer => \&timer);
	Slim::Player::ProtocolHandlers->registerHandler(music247e => 'Plugins::Music247e::ProtocolHandler');
	Slim::Player::ProtocolHandlers->registerHandler('music247e-playlist' => 'Plugins::Music247e::PlaylistHandler');

	$menus = Plugins::Music247e::Menus->new(
		accounts  => $accounts,
		string    => sub { my ($client, $tok, @a) = @_; cstring($client, $tok, @a) },
		client_id => sub { my $c = shift; $c ? $c->id : undef },
		on_tracks => sub { Plugins::Music247e::ProtocolHandler->cache_tracks(@_) },
	);

	$reporter = Plugins::Music247e::PlayReport->new(
		clock    => \&Time::HiRes::time,
		report   => \&_report,
		on_error => sub { $log->warn("Playback report failed: $_[0]") },
	);

	if (main::WEBUI) {
		require Plugins::Music247e::Settings;
		Plugins::Music247e::Settings->new(accounts => $accounts, timer => \&timer);
	}

	# tell LMS that the external scanner has an importer for us
	Slim::Music::Import->addImporter('Plugins::Music247e::Importer', { use => 1 }) if CAN_IMPORTER;

	Slim::Control::Request::subscribe(\&_onEvent, [['playlist'], ['newsong', 'stop', 'clear']]);
	Slim::Control::Request::subscribe(\&_onEvent, [['stop', 'pause', 'play']]);

	$class->SUPER::initPlugin(
		feed   => sub { my ($client, $cb, $args) = @_; $menus->top($client, $cb) },
		tag    => 'music247e',
		menu   => 'radios',
		is_app => 1,
		weight => 50,
	);
}

sub getDisplayName { 'PLUGIN_MUSIC247E' }

sub accounts { $accounts }

sub onlineLibraryNeedsUpdate {
	my ($class, $cb) = @_;
	return $cb->(0) unless CAN_IMPORTER;
	require Plugins::Music247e::Importer;
	return Plugins::Music247e::Importer->needsUpdate($cb);
}

sub getLibraryStats { if (CAN_IMPORTER) {
	require Plugins::Music247e::Importer;
	my $totals = Plugins::Music247e::Importer->getLibraryStats();
	return wantarray ? ('PLUGIN_MUSIC247E', $totals) : $totals;
} }

sub playerMenu { }

sub shutdownPlugin {
	Slim::Control::Request::unsubscribe(\&_onEvent);
}

sub _report {
	my ($account_id, $args) = @_;
	my $s = $accounts->session($account_id) or return;
	$s->{api}->report_playback($args, sub {
		my (undef, $err) = @_;
		$log->warn("reportPlayback failed: $err") if $err;
	});
}

sub _onEvent {
	my ($request) = @_;
	my $client = $request->client or return;
	$client = $client->master;
	my $id = $client->id;

	if ($request->isCommand([['playlist'], ['newsong']])) {
		my $song = $client->playingSong;
		my $url  = $song && $song->track ? $song->track->url : '';
		my ($account_id, $track_id) = Plugins::Music247e::ProtocolHandler::parse_url($url);
		if (!defined $track_id) {
			$reporter->start($id, undef);
			return;
		}
		my $meta = Plugins::Music247e::ProtocolHandler->meta_for($url) || {};
		$reporter->start($id, {
			account  => $account_id,
			track_id => $track_id,
			url      => $song->pluginData('music247e_url'),
			duration => $song->duration || $meta->{duration} || 0,
		});
	}
	elsif ($request->isCommand([['pause']]) || $request->isCommand([['play']])) {
		$client->isPaused ? $reporter->pause($id) : $reporter->resume($id);
	}
	else {
		$reporter->stop($id);
	}
}

1;
