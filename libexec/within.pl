#!/usr/bin/perl
# within.pl [-k <grace>] [-s <signal>] <seconds> <command> [args...]
#
# timeout(1) for a machine that has neither timeout nor gtimeout and has perl
# (a stock macOS before 27). The command runs in a process group of its own;
# at the limit the whole group gets the signal (TERM unless -s), and KILL
# <grace> seconds later (2 unless -k) if it is still there.
#
# Exit: the command's own status; 124 it was stopped at the limit; 137 it had
# to be killed; 127 it could not be started; 125 this script could not start.
use strict;
use warnings;
use POSIX ();

my ($grace, $sig) = (2, 'TERM');
while (@ARGV && $ARGV[0] =~ /^-/) {
    my $o = shift @ARGV;
    if    ($o eq '-k') { $grace = shift @ARGV }
    elsif ($o eq '-s') { $sig = shift @ARGV; $sig =~ s/^SIG//; }
    elsif ($o eq '--') { last }
    else { print STDERR "within: unknown option $o\n"; exit 125 }
}
my $limit = shift @ARGV;
unless (defined $limit && $limit =~ /^\d+(\.\d+)?s?$/ && defined $grace && $grace =~ /^\d+(\.\d+)?s?$/ && @ARGV) {
    print STDERR "usage: within.pl [-k <grace>] [-s <signal>] <seconds> <command> [args...]\n";
    exit 125;
}
s/s$// for ($limit, $grace);
# alarm takes whole seconds, and 0 would mean no alarm at all.
$limit = POSIX::ceil($limit) || 1;
$grace = POSIX::ceil($grace) || 1;

my $pid = fork();
defined $pid or do { print STDERR "within: fork: $!\n"; exit 125 };
if (!$pid) {
    POSIX::setpgid(0, 0);
    exec { $ARGV[0] } @ARGV or do { print STDERR "within: $ARGV[0]: $!\n"; POSIX::_exit(127) };
}
# Both sides set the group: whichever runs first, it is set before the alarm.
POSIX::setpgid($pid, $pid);

my $stage = 0;    # 0 running, 1 signalled at the limit, 2 killed
$SIG{ALRM} = sub {
    if ($stage == 0 && $sig ne 'KILL') { $stage = 1; kill $sig, -$pid; alarm $grace; }
    else { $stage = 2; kill 'KILL', -$pid; }
};
# Stopping this script stops what it started.
$SIG{$_} = sub { kill 'TERM', -$pid; } for qw(TERM INT HUP);
alarm $limit;
my $w;
do { $w = waitpid($pid, 0) } while ($w == -1 && $!{EINTR});
alarm 0;
# What the command left running in its group goes with it.
kill 'KILL', -$pid if $stage;
exit 137 if $stage == 2;
exit 124 if $stage == 1;
exit(($? & 127) ? 128 + ($? & 127) : $? >> 8);
