#!/bin/sh
# Compile all plugin modules inside the LMS image with LMS's bootstrap environment.
cd /lms
{
  echo 'package main;'
  grep -E '^use constant' slimserver.pl
  cat <<'PL'
sub HAS_AIO { 0 }
use FindBin qw($Bin);
use lib $Bin;
BEGIN { use Slim::bootstrap; use Slim::Utils::OSDetect; Slim::bootstrap->loadModules(); }
use lib '/plug';
use Slim::Utils::Log;
use Slim::Utils::Prefs;
my $rc = 0;
for my $m (@ARGV) {
	if (eval "require $m; 1") { print "OK   $m\n" } else { print "FAIL $m: $@\n"; $rc = 1 }
}
exit $rc;
PL
} > /lms/check-plugin.pl
cd /plug && MODS=$(find Plugins -name '*.pm' | sed 's/\.pm$//; s#/#::#g' | sort)
cd /lms && perl check-plugin.pl $MODS
