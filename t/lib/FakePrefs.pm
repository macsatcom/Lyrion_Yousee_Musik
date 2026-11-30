package FakePrefs;
use strict; use warnings;
sub new { bless { g => {}, c => {} }, shift }
sub get { $_[0]{g}{$_[1]} }
sub set { $_[0]{g}{$_[1]} = $_[2] }
sub client_get { $_[0]{c}{$_[1]}{$_[2]} }
sub client_set { $_[0]{c}{$_[1]}{$_[2]} = $_[3] }
1;
