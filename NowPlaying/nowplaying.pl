#!/usr/bin/perl
# Loads Nook's Now Playing library into this Apple-signed process and runs one
# of its functions: nook_stream or nook_send. Usage: nowplaying.pl <dylib> <function>
use strict;
use DynaLoader;
my ($library, $function) = @ARGV;
my $handle = DynaLoader::dl_load_file($library, 0) or die "Cannot load $library\n";
my $symbol = DynaLoader::dl_find_symbol($handle, $function) or die "No $function in $library\n";
DynaLoader::dl_install_xsub("main::run", $symbol);
main::run();
