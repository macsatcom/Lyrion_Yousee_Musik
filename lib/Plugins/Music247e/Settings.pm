package Plugins::Music247e::Settings;

use strict;
use warnings;

use base qw(Slim::Web::Settings);

use Slim::Utils::Log;
use Slim::Utils::Strings qw(string);

use Plugins::Music247e::Prefs;
use Plugins::Music247e::Services;

use constant LOGIN_TIMEOUT => 45;

my $log = logger('plugin.music247e');
my %STATUS;   # account id => last test-login result (not persisted)
my %DEPS;     # accounts, timer (LMS calls page handlers as class methods)

sub new {
	my ($class, %a) = @_;
	%DEPS = %a;
	return $class->SUPER::new;
}

sub name { Slim::Web::HTTP::CSRF->protectName('PLUGIN_MUSIC247E') }
sub page { Slim::Web::HTTP::CSRF->protectURI('plugins/Music247e/settings/basic.html') }

sub prefs { return (Plugins::Music247e::Prefs->prefs) }

sub _trim { my $v = shift // ''; $v =~ s/^\s+|\s+$//g; $v }

sub handler {
	my ($class, $client, $params, $callback, @args) = @_;
	my $self = $class;
	my $accounts = $DEPS{accounts};
	my @test;

	if ($params->{saveSettings}) {
		for my $acc ($accounts->list) {
			my $id = $acc->{id};
			if ($params->{"delete_$id"}) {
				$accounts->remove($id);
				delete $STATUS{$id};
				next;
			}
			my $lib = $params->{"library_$id"} ? 1 : 0;
			if ($lib != ($accounts->library_enabled($id) ? 1 : 0)) {
				eval { $accounts->update($id, { library => $lib }); 1 } or $STATUS{$id} = $@ =~ s/\n$//r;
			}
			my %f;
			$f{service}  = $params->{"service_$id"} if defined $params->{"service_$id"};
			$f{username} = _trim($params->{"username_$id"}) if defined $params->{"username_$id"};
			$f{quality}  = $params->{"quality_$id"} if defined $params->{"quality_$id"};
			if (defined $f{quality} && $f{quality} !~ /^(?:320|192)$/) {
				$STATUS{$id} = 'Invalid account: invalid quality';
				next;
			}
			my $pw = $params->{"password_$id"};
			$f{password} = $pw if defined $pw && length $pw;
			my $changed = grep { ($f{$_} // '') ne ($acc->{$_} // '') } keys %f;
			next unless $changed;
			eval { $accounts->update($id, \%f); 1 } or do { $STATUS{$id} = $@ =~ s/\n$//r; next };
			push @test, $id;
		}

		my $user = _trim($params->{new_username});
		my $q = $params->{new_quality} || 320;
		if (length $user && $q !~ /^(?:320|192)$/) {
			$params->{warning} = 'Invalid account: invalid quality';
		}
		elsif (length $user) {
			my $id = eval {
				$accounts->add({
					service  => $params->{new_service} || 'yousee',
					username => $user,
					password => $params->{new_password} // '',
					quality  => $q,
				});
			};
			if ($id) { push @test, $id }
			else     { $params->{warning} = $@ =~ s/\n$//r }
		}
	}

	return $self->_render($client, $params, $callback, \@args) unless @test;

	my $left = @test;
	my $done = 0;
	my $finish = sub {
		return if $done || --$left > 0;
		$done = 1;
		$self->_render($client, $params, $callback, \@args);
	};
	for my $id (@test) {
		$self->_test_login($id, $finish);
	}
	# never leave the browser hanging on a stuck login
	$DEPS{timer}->(LOGIN_TIMEOUT, sub {
		return if $done;
		$STATUS{$_} //= string('PLUGIN_MUSIC247E_STATUS_TIMEOUT') for @test;
		$done = 1;
		$self->_render($client, $params, $callback, \@args);
	});
	return;
}

sub _test_login {
	my ($self, $id, $cb) = @_;
	delete $STATUS{$id};
	my $s = eval { $DEPS{accounts}->session($id) };
	unless ($s) {
		$STATUS{$id} = 'Login failed: ' . ($@ ? $@ =~ s/\n$//r : 'account not found');
		return $cb->();
	}
	$s->{auth}->invalidate;
	$s->{auth}->get_token(
		sub { $STATUS{$id} = string('PLUGIN_MUSIC247E_STATUS_OK'); $cb->() },
		sub {
			my ($err) = @_;
			$err = "Login failed: $err" unless ($err // '') =~ /^Login failed/;
			$STATUS{$id} = $err;
			$log->warn("Test login for $id failed: $err");
			$cb->();
		},
	);
}

sub _render {
	my ($self, $client, $params, $callback, $args) = @_;
	$params->{music247e_accounts} = [ map { {
		id       => $_->{id},
		service  => $_->{service},
		username => $_->{username},
		quality  => $_->{quality},
		library  => $DEPS{accounts}->library_enabled($_->{id}),
		status   => $STATUS{ $_->{id} } // string('PLUGIN_MUSIC247E_STATUS_UNTESTED'),
	} } $DEPS{accounts}->list ];
	$params->{music247e_services} = [ map { {
		id    => $_->{id},
		label => string('PLUGIN_MUSIC247E_SERVICE_' . uc $_->{id}),
	} } sort { $b->{id} cmp $a->{id} } Plugins::Music247e::Services::list() ];
	my $body = $self->SUPER::handler($client, $params);
	$callback->($client, $params, $body, @$args);
}

1;
