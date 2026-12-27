#!/bin/sh
# platform: host-agnostic
#   usage: sh tests/test-renovate-config.sh
#          Runs each custom manager of .github/renovate.json over the files it names, as the regex
#          manager would read them, and checks what it takes from each, how it orders versions, that
#          every pin but those a parent names has a manager, and that the two files naming remill's release
#          agree. Perl, for its JSON::PP and (?<name>) captures: Mac OS X 10.9 ships no python3.
#          Renovate itself and its schema validator are not run here. Exits 77 with no such perl.
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
perl -MJSON::PP -e1 2> /dev/null || { echo "SKIP: no perl with JSON::PP"; exit 77; }
perl - "$ROOT" <<'PL'
use strict;
use warnings;
use JSON::PP;

my $root = shift;
sub fail { print STDERR "FAIL: @_\n"; exit 1 }
sub slurp {
  my ($f) = @_;
  open my $h, '<', "$root/$f" or fail("cannot read $f: $!");
  local $/;
  return scalar <$h>;
}
sub pin { my ($key, $f) = @_; slurp($f) =~ /^$key=(\S+)$/m or fail("$f has no $key="); return $1 }
sub bare { my ($f) = @_; slurp($f) =~ /^(\S+)\s*\z/ or fail("$f is not one bare value"); return $1 }

my $c = eval { JSON::PP->new->decode(slurp('.github/renovate.json')) };
fail(".github/renovate.json is not JSON: $@") unless $c;
grep { $_ eq 'github>Mavergreen/shipyard' } @{ $c->{extends} || [] }
  or fail('extends lacks github>Mavergreen/shipyard');
my @managers = @{ $c->{customManagers} || [] };
my @rules = @{ $c->{packageRules} || [] };

sub manager_for {
  my ($f) = @_;
  my @m = grep {
    my $m = $_;
    grep { m{^/(.*)/\z}s or fail("managerFilePatterns: $_ is not /regex/"); $f =~ /$1/ }
      @{ $m->{managerFilePatterns} }
  } @managers;
  return @m;
}

# The one manager of $f, what its matchStrings take from the file, and the depName that results.
sub extract {
  my ($f) = @_;
  my @m = manager_for($f);
  @m == 1 or fail(scalar(@m) . " managers match $f, not one");
  my $m = $m[0];
  $m->{customType} eq 'regex' or fail("$f: customType is not regex");
  my $text = slurp($f);
  my %got;
  for my $s (@{ $m->{matchStrings} }) {
    # No /m: ^ and $ are the file's ends, as in a JavaScript regex without the m flag.
    if ($text =~ /$s/) { %got = %+; last }
  }
  %got or fail("$f: no matchString matches");
  my $dep = $m->{depNameTemplate} || $got{depName} || $got{packageName};
  return ($m, \%got, $dep);
}

sub version_key {
  my ($m, $v) = @_;
  my $t = $m->{versioningTemplate} || '';
  $t =~ /^regex:(.*)\z/s or fail("$m->{datasourceTemplate} manager's versioning is not regex: $t");
  my $re = $1;
  return undef unless $v =~ /$re/;
  my %g = %+;
  return join '.', map { sprintf '%08d', $g{$_} || 0 } qw(major minor patch build revision);
}

sub newer {
  my ($m, $old, $new) = @_;
  my ($a, $b) = (version_key($m, $old), version_key($m, $new));
  defined $a or fail("the versioning cannot read $old");
  defined $b or fail("the versioning cannot read $new");
  $b gt $a or fail("the versioning does not order $new after $old");
}
sub ignored {
  my ($m, @v) = @_;
  defined version_key($m, $_) and fail("$_ would be a candidate version") for @v;
}

my %tracked;

# remill: the upstream, named twice.
my $upstream = bare('UPSTREAM_VERSION');
my ($um, $ug, $udep) = extract('UPSTREAM_VERSION');
$tracked{UPSTREAM_VERSION} = 1;
$um->{datasourceTemplate} eq 'github-tags' or fail('UPSTREAM_VERSION: not github-tags');
$udep eq 'lifting-bits/remill' or fail("UPSTREAM_VERSION: depName is $udep");
$ug->{currentValue} eq $upstream or fail("UPSTREAM_VERSION: took $ug->{currentValue}");
my $extract = $um->{extractVersionTemplate} || fail('UPSTREAM_VERSION: no extractVersionTemplate');
"v$upstream" =~ /$extract/ && $+{version} eq $upstream or fail("extractVersion does not read v$upstream");
"v$upstream-rc1" =~ /$extract/ and fail('extractVersion reads a release candidate');

# The pinned sources, each REPO, REF, DIGEST, SHA256.
my %tags = (
  remill => [ 'v6.0.1', 'v6.0.2', 'v6.0.10' ],
  glog => [ 'v0.7.1', 'v0.7.2', 'v0.10.0' ],
  googletest => [ 'v1.17.0', 'v1.17.1', 'v1.100.0' ],
);
my @deps;
for my $n (qw(remill gflags glog googletest)) {
  my $f = "components/$n/version";
  my ($m, $g, $dep) = extract($f);
  $tracked{$f} = 1;
  $m->{datasourceTemplate} eq 'git-refs' or fail("$f: not git-refs");
  (my $repo = pin('REPO', $f)) =~ s/\.git\z//;
  ($g->{packageName} || $m->{packageNameTemplate} || '') eq $repo
    or fail("$f: packageName is not $repo");
  ($g->{currentValue} || '') eq pin('REF', $f) or fail("$f: currentValue is not REF");
  ($g->{currentDigest} || '') eq pin('DIGEST', $f) or fail("$f: currentDigest is not DIGEST");
  if ($tags{$n}) {
    my @t = @{ $tags{$n} };
    defined version_key($m, pin('REF', $f)) or fail("$f: the versioning cannot read its REF");
    newer($m, $t[0], $t[1]);
    newer($m, $t[1], $t[2]);
    ignored($m, "$t[2]-rc1", 'main', 'master');
  } else {
    pin('REF', $f) eq 'main' or fail("$f: REF is not a branch");
    $m->{versioningTemplate} and fail("$f: a branch pin needs no versioningTemplate");
  }
  push @deps, [ $f, $dep ];
}

# The two files name one release, and Renovate moves them in one group.
pin('REF', 'components/remill/version') eq "v$upstream"
  or fail("UPSTREAM_VERSION is $upstream but components/remill/version's REF is not v$upstream");
my @remill_deps = ($udep, $deps[0][1]);
my %group;
for my $d (@remill_deps) {
  my @g = map { $_->{groupName} }
    grep { $_->{groupName} && grep { $_ eq $d } @{ $_->{matchDepNames} || [] } } @rules;
  @g == 1 or fail("$d is not in exactly one group");
  $group{$g[0]} = 1;
}
keys %group == 1 or fail('remill and UPSTREAM_VERSION are in different groups: ' . join(', ', keys %group));

# The sibling products: bare release tags, -mavericks.N compared by N.
for my $p ([ 'llvm22', 'Mavergreen/llvm-22' ], [ 'clang22', 'Mavergreen/clang-22' ], [ 'ninja', 'Mavergreen/ninja' ]) {
  my ($n, $want) = @$p;
  my $f = "components/$n/version";
  my ($m, $g, $dep) = extract($f);
  $tracked{$f} = 1;
  $m->{datasourceTemplate} eq 'github-releases' or fail("$f: not github-releases");
  $dep eq $want or fail("$f: depName is $dep, not $want");
  $g->{currentValue} eq bare($f) or fail("$f: took $g->{currentValue}");
  newer($m, '22.1.8-mavericks.9', '22.1.8-mavericks.10');
  newer($m, '22.1.8-mavericks.51', '22.1.9-mavericks.1');
  defined version_key($m, bare($f)) or fail("$f: the versioning cannot read the pin");
  ignored($m, 'feed-22');
}

# What a parent names has no manager: build/fetch-upstreams.sh holds each to its parent.
my %moves = (sleigh => 'remill', xed => 'remill', mbuild => 'remill', ghidra => 'sleigh');
for my $n (sort keys %moves) {
  my $f = "components/$n/version";
  manager_for($f) and fail("$f has a manager");
  $tracked{$f} = 1;
  slurp('INGREDIENTS.md') =~ m{^\|.*`\Q$f\E`: moves only with $moves{$n} \|}m
    or fail("INGREDIENTS.md does not list $f as moving only with $moves{$n}");
}

for my $f (glob "$root/components/*/version") {
  (my $r = $f) =~ s{^\Q$root\E/}{};
  $tracked{$r} or fail("$r: this test knows no manager for it");
}

# What the Linux archive is built in: ubuntu 22.04's digest moves, and the release never does.
{
  my $f = 'build/linux/base-image';
  my ($m, $g, $dep) = extract($f);
  $m->{datasourceTemplate} eq 'docker' or fail("$f: not docker");
  "$dep:$g->{currentValue}\@$g->{currentDigest}" eq bare($f) or fail("$f: took $dep:$g->{currentValue}\@$g->{currentDigest}");
  my @r = grep { grep { $_ eq $f } @{ $_->{matchFileNames} || [] } } @rules;
  @r == 1 && ($r[0]{allowedVersions} || '') eq '/^22\\.04$/' or fail("$f: no rule keeps it on 22.04");
}

# No managed pin needs holding back from the family's automerge.
for my $r (@rules) {
  exists $r->{automerge} and fail('a packageRule sets automerge');
}
grep { $_ eq '342268518+mavergreen-pins-bot[bot]@users.noreply.github.com' } @{ $c->{gitIgnoredAuthors} || [] }
  or fail('gitIgnoredAuthors lacks the pins bot');

print "PASS: test-renovate-config\n";
PL
