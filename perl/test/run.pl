#!/usr/bin/env perl

# The whole suite: pure sections by direct call, driver sections by command
# list, and a coverage guard above both.
#
# A plain runner rather than Test::More, for the same reason the port has
# no CPAN dependencies: a conformance suite whose only job is to run one
# corpus and report which entries disagree does not need a framework, and
# TAP would add a layer between a disagreement and the line that names it.

use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/../lib", "$FindBin::Bin";

use Corpus;
use Driver;
use Voxgig::Plugin qw(
    parse_ref format_ref check_name check_tag canon_ref
    apply_env parse_range satisfies resolve_capability resolve_graph
    resolve_candidates resolve_from normalize_config resolve_options
    resolve_order
);

# A WARNING IS A FAILURE HERE, not a footnote on stderr. Perl's default is
# to warn about an undefined value and carry on with the empty string,
# which surfaces as a corpus disagreement three functions from the mistake
# - or, worse, as no disagreement at all: a mutation making `order_declared`
# treat an ABSENT constraint as declared survives the corpus and is visible
# only as "Use of uninitialized value" from the target match.
$SIG{__WARN__} = sub { die "warning: $_[0]" };

my @FAILURES;
my %RAN = (sections => 0, entries => 0);

sub report {
    my ($name, $group, $i, $entry, $why) = @_;
    push @FAILURES, "$name/" . Corpus::label($group, $i, $entry) . ": $why";
    return;
}

# Dispatch every group, and fail on a group the runner does not know - a
# group silently not run is worse than a failure.
sub run_section {
    my ($name, $subject) = @_;
    my $groups = Corpus::section($name);
    $RAN{sections}++;
    for my $group (sort keys %$groups) {
        my $fn = $subject->{$group};
        if (!defined $fn) {
            push @FAILURES, "$name: corpus group with no subject: $group";
            next;
        }
        my $set = $groups->{$group};
        for my $i (0 .. $#$set) {
            $RAN{entries}++;
            my $why = Corpus::check($set->[$i], $fn);
            report($name, $group, $i, $set->[$i], $why) if defined $why;
        }
    }
    return;
}

# ---- pure sections --------------------------------------------------

my $parse  = sub { parse_ref($_[0]->{in}) };
my $format = sub {
    my $args = $_[0]->{args} // [];
    return format_ref($args->[0], $args->[1]);
};
my $name = sub { check_name($_[0]->{in}) };
my $tag  = sub { check_tag($_[0]->{in}) };

run_section('ref', {
    parse => $parse, parsebad => $parse,
    format => $format, formatbad => $format,
    canon => sub { canon_ref($_[0]->{in}) },
    name => $name, tag => $tag, bound => $name, boundtag => $tag,
});

my $env = sub { apply_env($_[0]->{in}) };
run_section('env', {
    option => $env, value => $env, toggle => $env,
    profile => $env, ambiguous => $env, reserved => $env,
});

my $rng = sub { parse_range($_[0]->{in}) };
run_section('version', {
    range => $rng, rangebad => $rng,
    satisfies => sub { satisfies($_[0]->{in}{version}, $_[0]->{in}{range}) },
});

my $cap = sub { resolve_capability($_[0]->{in}{req}, $_[0]->{in}{candidates}) };
run_section('capability', { match => $cap, nested => $cap, rank => $cap });

my $graph = sub { resolve_graph($_[0]->{in}) };
run_section('graph', { resolve => $graph, blocked => $graph });

run_section('resolve', {
    candidates => sub { resolve_candidates($_[0]->{in}{name}, $_[0]->{in}{sources}) },
    from => sub { resolve_from($_[0]->{in}) },
});

# `config` picks its subject by group PREFIX rather than by name, because
# the two functions split the section cleanly.
my $configgroups = Corpus::section('config');
$RAN{sections}++;
for my $group (sort keys %$configgroups) {
    my $fn;
    if (0 == index($group, 'norm')) {
        $fn = sub { normalize_config($_[0]->{in}) };
    }
    elsif (0 == index($group, 'opt')) {
        $fn = sub { resolve_options($_[0]->{in}) };
    }
    if (!defined $fn) {
        push @FAILURES, "config: corpus group with no subject: $group";
        next;
    }
    my $set = $configgroups->{$group};
    for my $i (0 .. $#$set) {
        $RAN{entries}++;
        my $why = Corpus::check($set->[$i], $fn);
        report('config', $group, $i, $set->[$i], $why) if defined $why;
    }
}

# ---- driver sections ------------------------------------------------

my @DRIVER_SECTIONS = qw(
    lifecycle order point export depend
    declare state resource nest trace apply error
);

for my $section (@DRIVER_SECTIONS) {
    my $groups = Corpus::section($section);
    $RAN{sections}++;
    for my $group (sort keys %$groups) {
        my $set = $groups->{$group};
        for my $i (0 .. $#$set) {
            $RAN{entries}++;
            my $entry = $set->[$i];
            if ('ARRAY' ne (ref($entry->{in}) // '')) {
                report($section, $group, $i, $entry, 'driver entry without a command list in `in`');
                next;
            }
            my $why = Corpus::check($entry, sub { Driver::drive($_[0]->{in}) });
            report($section, $group, $i, $entry, $why) if defined $why;
        }
    }
}

# ---- the port's own cases -------------------------------------------
#
# What the corpus cannot state, because its reader makes every value anew.

# A band a host made as a number is still one once it has been printed.
{
    my $band = 2;
    my $printed = "$band";
    my $order = join ',', @{ resolve_order([
        { ref => 'a', pos => 0, order => { band => $band } },
        { ref => 'b', pos => 1, order => { band => 1 } },
    ]) };
    push @FAILURES, "a band once used as text orders as $order"
        if 'b,a' ne $order;
}

# Two whole bands that one double holds tie, as they do in the canonical.
{
    my $order = join ',', @{ resolve_order([
        { ref => 'a', pos => 0, order => { band => 9007199254740993 } },
        { ref => 'b', pos => 1, order => { band => 9007199254740992 } },
    ]) };
    push @FAILURES, "bands past 2^53 that one double holds order as $order"
        if 'a,b' ne $order;
}

# JSON cannot state NaN, so the corpus holds no band of it.
{
    my $inf = 9**9**9;
    my $nan = $inf - $inf;

    my $order = sub {
        return join ' ', @{ resolve_order([ map {
            my ($ref, $pos, @band) = @$_;
            { ref => $ref, pos => $pos, (@band ? (order => { band => $band[0] }) : ()) }
        } @_ ]) };
    };

    my $pick = sub {
        my $out = Voxgig::Plugin::Point::point_provider([ map {
            { ref => $_->[0], point => 'v', fn => undef, band => $_->[1] }
        } @_ ], { kind => 'provider' });
        return "$out->{winner}{ref} over " . join ' ', @{ $out->{shadowed} };
    };

    my $host = sub {
        my ($last, @bands) = @_;
        my @cmds = ({ do => 'host', points => { v => { kind => 'provider' } } });
        while (my ($name, $band) = splice @bands, 0, 2) {
            push @cmds, { do => 'ready', ref => "provider\$$name", definition => 'provider',
                          options => { point => 'v', value => uc $name },
                          order => { band => $band } };
        }
        push @cmds, { do => $last, point => 'v' };
        my $result = Driver::drive(\@cmds)->{result};
        return 'ARRAY' eq ref $result ? join ' ', @$result : "$result";
    };

    my @first = (a => $nan, b => 1, c => 0);
    my @second = (a => 1, b => $nan, c => 0);
    my @third = (a => $nan, b => -1);

    for my $case (
        ['order: 1 then NaN', 'a b', sub { $order->(['b', 1, 1], ['a', 0, $nan]) }],
        ['order: NaN twice', 'a b', sub { $order->(['b', 1, $nan], ['a', 0, $nan]) }],
        ['order: 1, NaN, 0', 'b c a', sub { $order->(['a', 0, 1], ['b', 1, $nan], ['c', 2, 0]) }],
        ['order: NaN twice and none', 'a b c', sub { $order->(['b', 1, $nan], ['c', 2, $nan], ['a', 0]) }],
        ['order: NaN then -1', 'b a', sub { $order->(['a', 0, $nan], ['b', 1, -1]) }],
        ['pick: NaN twice', 'a over b', sub { $pick->(['b', $nan], ['a', $nan]) }],
        ['pick: 1, NaN, 2', 'b over c a', sub { $pick->(['c', 1], ['a', $nan], ['b', 2]) }],
        ['pick: -1 then NaN', 'a over b', sub { $pick->(['b', -1], ['a', $nan]) }],
        ['host NaN, 1, 0: order', 'provider$a provider$c provider$b', sub { $host->('order', @first) }],
        ['host NaN, 1, 0: provider', 'B', sub { $host->('provider', @first) }],
        ['host NaN, 1, 0: shadowed', 'provider$a provider$c', sub { $host->('shadowed', @first) }],
        ['host 1, NaN, 0: order', 'provider$b provider$c provider$a', sub { $host->('order', @second) }],
        ['host 1, NaN, 0: provider', 'A', sub { $host->('provider', @second) }],
        ['host 1, NaN, 0: shadowed', 'provider$b provider$c', sub { $host->('shadowed', @second) }],
        ['host NaN, -1: order', 'provider$b provider$a', sub { $host->('order', @third) }],
        ['host NaN, -1: provider', 'A', sub { $host->('provider', @third) }],
        ['host NaN, -1: shadowed', 'provider$b', sub { $host->('shadowed', @third) }],
    ) {
        my ($name, $want, $run) = @$case;
        my $got = eval { $run->() };
        if (!defined $got) {
            ($got = "raised $@") =~ s/ at .*//s;
        }
        push @FAILURES, "nan band: $name: got $got, want $want" if $want ne $got;
    }
}

# A priority JSON cannot state, so the corpus holds none of these.
{
    my $inf = 9**9**9;
    my $nan = $inf - $inf;
    my $negzero = -1 / $inf;

    my $rank = sub {
        return join ' ', map { $_->{ref} } @{ resolve_capability({ name => 's' }, [ map {
            my ($ref, $pos, @priority) = @$_;
            { ref => $ref, pos => $pos,
              provides => { name => 's', (@priority ? (priority => $priority[0]) : ()) } }
        } @_ ]) };
    };

    # Every step-th priority is NaN, in a list long enough for any sort.
    # The want is worked out here, NaN as 0 and then by place, and the
    # mark is the same sum in every port.
    my $long = sub {
        my ($count, $step) = @_;
        my (@given, @keys);
        for my $i (0 .. $count - 1) {
            my $key = ($i * 13) % 40 - 20;
            push @given, ["r$i", $i, 0 == $i % $step ? $nan : $key];
            push @keys, [0 == $i % $step ? 0 : $key, $i];
        }
        my @want = map { $_->[1] } sort { $a->[0] <=> $b->[0] || $a->[1] <=> $b->[1] } @keys;
        my $mark = 0;
        $mark += ($_ + 1) * $want[$_] for 0 .. $#want;
        my $same = $rank->(@given) eq join ' ', map { "r$_" } @want;
        return ($same ? 'true' : 'false') . " $mark";
    };

    # A number a host made is still one once it has been printed.
    my $printed = 2;
    my $text = "$printed";

    for my $case (
        ['NaN then -1', 'b a', sub { $rank->(['a', 0, $nan], ['b', 1, -1]) }],
        ['NaN then 1', 'a b', sub { $rank->(['a', 0, $nan], ['b', 1, 1]) }],
        ['1 then NaN', 'b a', sub { $rank->(['a', 0, 1], ['b', 1, $nan]) }],
        ['-1 then NaN', 'a b', sub { $rank->(['a', 0, -1], ['b', 1, $nan]) }],
        ['NaN twice', 'a b', sub { $rank->(['b', 1, $nan], ['a', 0, $nan]) }],
        ['NaN and none', 'a b', sub { $rank->(['b', 1, $nan], ['a', 0]) }],
        ['none and NaN', 'a b', sub { $rank->(['b', 1], ['a', 0, $nan]) }],
        ['1, NaN, -1', 'c b a', sub { $rank->(['a', 0, 1], ['b', 1, $nan], ['c', 2, -1]) }],
        ['infinite then 1e308', 'b a', sub { $rank->(['a', 0, $inf], ['b', 1, 1e308]) }],
        ['1e308 then infinite', 'a b', sub { $rank->(['a', 0, 1e308], ['b', 1, $inf]) }],
        ['-1e308 then -infinite', 'b a', sub { $rank->(['a', 0, -1e308], ['b', 1, -$inf]) }],
        ['-infinite then -1e308', 'a b', sub { $rank->(['a', 0, -$inf], ['b', 1, -1e308]) }],
        ['infinite twice', 'a b', sub { $rank->(['b', 1, $inf], ['a', 0, $inf]) }],
        ['-infinite twice', 'a b', sub { $rank->(['b', 1, -$inf], ['a', 0, -$inf]) }],
        ['infinite then -infinite', 'b a', sub { $rank->(['a', 0, $inf], ['b', 1, -$inf]) }],
        ['-infinite then infinite', 'a b', sub { $rank->(['a', 0, -$inf], ['b', 1, $inf]) }],
        ['0 then -0', 'a b', sub { $rank->(['b', 1, $negzero], ['a', 0, 0]) }],
        ['-0 then 0', 'a b', sub { $rank->(['b', 1, 0], ['a', 0, $negzero]) }],
        ['-0 among fractions', 'd b c a',
         sub { $rank->(['a', 0, 0.5], ['b', 1, $negzero], ['c', 2, 0], ['d', 3, -0.5]) }],
        # Perl's own whole numbers.
        ['two that share a double', 'a b',
         sub { $rank->(['b', 1, 9007199254740992], ['a', 0, 9007199254740993]) }],
        ['two that share a double, the other way', 'a b',
         sub { $rank->(['b', 1, 9007199254740993], ['a', 0, 9007199254740992]) }],
        ['the largest whole number, then 2^64', 'a b',
         sub { $rank->(['b', 1, 18446744073709551616.0], ['a', 0, 18446744073709551615]) }],
        ['once printed', 'b a', sub { $rank->(['a', 0, $printed], ['b', 1, 1]) }],
        ['96, every third NaN', 'true 250013', sub { $long->(96, 3) }],
        ['40, every third NaN', 'true 14902', sub { $long->(40, 3) }],
        ['128, every second NaN', 'true 563670', sub { $long->(128, 2) }],
        ['200, every fifth NaN', 'true 2007400', sub { $long->(200, 5) }],
    ) {
        my ($name, $want, $run) = @$case;
        my $got = eval { $run->() };
        if (!defined $got) {
            ($got = "raised $@") =~ s/ at .*//s;
        }
        push @FAILURES, "priority: $name: got $got, want $want" if $want ne $got;
    }
}

# ---- coverage -------------------------------------------------------
#
# EVERY CORPUS SECTION IS RUN. The per-section dispatch already fails on a
# GROUP with no subject; this closes the level above, because a whole
# SECTION the runner never mentions is a section silently not run.

my @PURE_SECTIONS = qw(ref env version capability graph resolve config);

my $spec = Corpus::corpus();
my $primary = $spec->{primary} // {};

# The corpus metadata block is what turns on strict entry validation in
# every runner, so a corpus that lost it must not silently downgrade this
# port's checking.
push @FAILURES, 'corpus PLUGIN.version must be 1'
    if 1 != (($spec->{PLUGIN} // {})->{version} // 0);

my %run = map { $_ => 1 } (@PURE_SECTIONS, @DRIVER_SECTIONS);
my @missing = sort grep { !$run{$_} } keys %$primary;
push @FAILURES, 'corpus sections no test runs: ' . join(', ', @missing)
    if @missing;
my @extra = sort grep { !exists $primary->{$_} } keys %run;
push @FAILURES, 'tests name sections the corpus does not have: '
    . join(', ', @extra) if @extra;

# A floor, not a fixture: the corpus grows, and a run that suddenly covers
# a fraction of it is the failure worth catching.
push @FAILURES, "only $RAN{entries} corpus entries reachable"
    if $RAN{entries} < 400;

# ---- report ---------------------------------------------------------

if (!@FAILURES) {
    print "perl: $RAN{entries} corpus entries across $RAN{sections} sections, all pass\n";
    exit 0;
}

print STDERR "$_\n" for @FAILURES;
print STDERR "\nperl: " . scalar(@FAILURES) . " failure(s) of $RAN{entries} entries\n";
exit 1;
