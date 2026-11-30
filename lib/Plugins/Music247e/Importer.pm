package Plugins::Music247e::Importer;

# Online-library importer. startScan runs in the scanner process with blocking
# HTTP; needsUpdate runs in the server with the plugin's async sessions.

use strict;
use warnings;

BEGIN {
	eval {
		require Slim::Plugin::OnlineLibraryBase;
		our @ISA = qw(Slim::Plugin::OnlineLibraryBase);
	};
}

use Time::HiRes ();

use Slim::Utils::Cache;
use Slim::Utils::Log;
use Slim::Utils::Prefs;
use Slim::Utils::Strings qw(string);
use Slim::Utils::Versions;

use Plugins::Music247e::LibraryScan;
use Plugins::Music247e::Services;

use constant CAN_IMPORTER => (Slim::Utils::Versions->compareVersions($::VERSION, '8.0.0') >= 0);
use constant CACHE_TTL    => 86400 * 30;
use constant PLAYLIST_URL => 'music247e-playlist://';

my $log   = logger('plugin.music247e');
my $prefs = preferences('plugin.music247e');
my $cache = Slim::Utils::Cache->new;

sub initPlugin {
	my $class = shift;
	if (!CAN_IMPORTER) {
		$log->warn('The library importer feature requires at least Lyrion Music Server 8.');
		return;
	}
	$class->SUPER::initPlugin(@_);
}

sub trackUriPrefix { 'music247e://' }

sub _fp_key { "music247e_lib_fp_$_[0]" }
use constant ACCOUNTS_KEY => 'music247e_lib_accounts';

sub _enabled { Plugins::Music247e::LibraryScan::enabled_accounts($prefs->get('accounts')) }

sub _ignorePlaylists {
	my $class = shift;
	return $class->can('ignorePlaylists') && $class->ignorePlaylists;
}

# Scanner-only API: own in-memory login, never reads or writes the stored refresh token.
sub _sync_api {
	my ($acc) = @_;
	require Plugins::Music247e::API;
	require Plugins::Music247e::Auth;
	require Plugins::Music247e::SyncHTTP;
	my $svc  = Plugins::Music247e::Services::get($acc->{service});
	my $http = Plugins::Music247e::SyncHTTP->new(agent => Slim::Utils::Misc::userAgentString());
	my $auth = Plugins::Music247e::Auth->new(
		http             => $http,
		service          => $acc->{service},
		username         => $acc->{username},
		password         => $acc->{password},
		refresh_token    => undef,
		on_refresh_token => sub { },
	);
	my $lang = lc(preferences('server')->get('language') || 'EN');
	return Plugins::Music247e::API->new(
		http     => $http,
		auth     => $auth,
		endpoint => $svc->{endpoint},
		locale   => $lang eq 'da' ? 'da' : 'en',
		timer    => sub { Time::HiRes::sleep($_[0]) if $_[0] > 0; $_[1]->() },
	);
}

sub startScan { if (main::SCANNER) {
	my $class = shift;

	my $accounts = _enabled();
	my $dbh = Slim::Schema->dbh;
	my $clear = sub {
		my ($id) = @_;
		$dbh->do('DELETE FROM tracks WHERE url LIKE ?', undef, PLAYLIST_URL . (defined $id ? "$id/" : '') . '%');
	};
	my $cached = $cache->get(ACCOUNTS_KEY);

	# accounts no longer importing: their tracks go via deleteRemovedTracks, playlists here
	$clear->($_) for Plugins::Music247e::LibraryScan::removed_accounts($cached, $accounts);

	if (@$accounts) {
		$class->initOnlineTracksTable();

		my $progress = Slim::Utils::Progress->new({
			type  => 'importer',
			name  => 'plugin_music247e_library',
			total => scalar @$accounts * 3,
			every => 1,
		});

		my $scan = Plugins::Music247e::LibraryScan->new(
			api_for          => \&_sync_api,
			ignore_playlists => $class->_ignorePlaylists,
			playlists_only   => Slim::Music::Import->scanPlaylistsOnly(),
			progress         => sub {
				my ($what, $id) = @_;
				$progress->update(string('PLUGIN_MUSIC247E_PROGRESS_READ_' . uc $what, $id));
			},
			store_tracks     => sub {
				my ($rows, $label) = @_;
				$class->storeTracks($rows, undef, $label);
				Slim::Schema->forceCommit;
			},
			add_artist       => sub {
				my ($a) = @_;
				my $name = $class->can('normalizeContributorName') ? $class->normalizeContributorName($a->{name}) : $a->{name};
				Slim::Schema::Contributor->add({ artist => $name, extid => $a->{extid} });
			},
			clear_playlists  => $clear,
			store_playlist   => sub {
				my ($pl, $urls) = @_;
				my $obj = Slim::Schema->updateOrCreate({
					url             => $pl->{url},
					playlist        => 1,
					integrateRemote => 1,
					attributes      => {
						TITLE        => $pl->{title},
						COVER        => $pl->{cover},
						AUDIO        => 1,
						EXTID        => $pl->{extid},
						CONTENT_TYPE => 'ssp',
					},
				});
				$obj->setTracks($urls) if $obj;
				Slim::Schema->forceCommit;
			},
			done_account     => sub { $cache->set(_fp_key($_[0]), $_[1], CACHE_TTL) },
			log              => sub {
				my ($level, $msg) = @_;
				$level eq 'error' ? $log->error($msg) : (main::INFOLOG && $log->is_info && $log->info($msg));
			},
		);

		my $res = $scan->run($accounts);

		# a failed account would otherwise lose all its tracks
		if ($res->{failed}) {
			$log->warn("Library import incomplete, keeping previously imported tracks");
		}
		else {
			$class->deleteRemovedTracks();
		}
		$progress->final;
	}
	else {
		$log->info('Library import: no accounts with library import enabled');
		if (Plugins::Music247e::LibraryScan::should_purge($cached)) {
			$clear->();
			$class->_purgeTracks;
		}
	}

	$cache->set(ACCOUNTS_KEY, Plugins::Music247e::LibraryScan::accounts_key($accounts), CACHE_TTL);
	Slim::Schema->forceCommit;
	Slim::Music::Import->endImporter($class);
} }

# deleteRemovedTracks refuses to run with an empty online_tracks table, so remove
# everything ourselves (same helper, so orphaned albums/contributors go too).
sub _purgeTracks { if (main::SCANNER) {
	my $class = shift;
	my $dbh = Slim::Schema->dbh;
	my $sql = "SELECT DISTINCT(url) FROM tracks WHERE url LIKE '" . $class->trackUriPrefix . "%'";
	my ($count) = $dbh->selectrow_array("SELECT COUNT(*) FROM ( $sql ) AS t1");
	return unless $count;
	$log->info("Library import: removing $count tracks");
	my $changes = 0;
	my $paths;
	Slim::Utils::Scanner::Local->deleteTracks($dbh, \$changes, \$paths, '', {
		name         => 'online music library tracks',
		count        => $count,
		progressName => 'online_library_deleted',
		sql          => $sql,
	}, {
		types    => 'audio',
		no_async => 1,
		progress => 1,
	});
} }

# Server process: compare the current library state with the last scan.
sub needsUpdate {
	my ($class, $cb) = @_;
	require Plugins::Music247e::Plugin;
	my $accounts = Plugins::Music247e::Plugin->accounts;
	return $cb->(0) unless $accounts;

	Plugins::Music247e::LibraryScan::needs_update(
		accounts        => _enabled(),
		api_for         => sub { my $s = $accounts->session($_[0]{id}); $s ? $s->{api} : undef },
		cached_accounts => $cache->get(ACCOUNTS_KEY),
		cached_fp       => sub { $cache->get(_fp_key($_[0])) },
		cb              => sub {
			main::INFOLOG && $log->is_info && $log->info('Library needs update: ' . ($_[0] ? 'yes' : 'no'));
			$cb->($_[0]);
		},
	);
}

1;
