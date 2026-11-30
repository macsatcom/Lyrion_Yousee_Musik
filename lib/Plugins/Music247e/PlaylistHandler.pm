package Plugins::Music247e::PlaylistHandler;

# Scheme for imported playlists (music247e-playlist://<account>/<id>). The
# tracks live in the database; this only stops LMS treating the URL as a file.

use strict;
use warnings;

sub isRemote    { 1 }
sub isAudio     { 0 }
sub contentType { 'ssp' }
sub canDirectStream { 0 }

sub getMetadataFor { {} }

1;
