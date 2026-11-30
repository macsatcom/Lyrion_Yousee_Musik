package Plugins::Music247e::Prefs;

# Adapter from Slim::Utils::Prefs to the get/set/client_get/client_set
# interface used by Accounts. Client ids are $client->id (MAC address).

use strict;
use warnings;

use Slim::Utils::Prefs;

my $prefs = preferences('plugin.music247e');

sub new { bless {}, shift }

sub prefs { $prefs }

sub get { $prefs->get($_[1]) }
sub set { $prefs->set($_[1], $_[2]) }

sub _client {
	my ($id) = @_;
	my $client = Slim::Player::Client::getClient($id);
	return $client ? $prefs->client($client) : Slim::Utils::Prefs::Client->new($prefs, $id);
}

sub client_get {
	my ($self, $id, $key) = @_;
	return undef unless defined $id;
	return _client($id)->get($key);
}

sub client_set {
	my ($self, $id, $key, $value) = @_;
	return unless defined $id;
	_client($id)->set($key, $value);
}

1;
