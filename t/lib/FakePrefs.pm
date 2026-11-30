package FakePrefs;
use JSON::PP;
use strict; use warnings;
sub new { bless { g => {}, c => {} }, shift }
sub _cp { defined $_[0] ? JSON::PP->new->allow_nonref->decode(JSON::PP->new->allow_nonref->canonical->encode($_[0])) : undef }
sub get { _cp($_[0]{g}{$_[1]}) }
sub set { $_[0]{g}{$_[1]} = _cp($_[2]) }
sub client_get { $_[0]{c}{$_[1]}{$_[2]} }
sub client_set { $_[0]{c}{$_[1]}{$_[2]} = $_[3] }
1;
