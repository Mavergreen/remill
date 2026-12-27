# Build ingredients

Every source a build fetches is a commit digest plus the SHA-256 of GitHub's tarball of that commit,
fetched by `build/fetch-upstreams.sh`. The Mavergreen products are release tags, verified against that
release's `SHA256SUMS`.

For Intel and Apple Silicon Macs: an installer package, which requires the llvm22 and libcxx22
products, and a standalone archive, which bundles what remill uses of both. For x86_64 Linux: one archive, which
requires both ("Linux archive", below).

| Ingredient | Pinned in |
|---|---|
| remill (own upstream) | `UPSTREAM_VERSION`, `components/remill/version` |
| Intel XED | `components/xed/version`: moves only with remill |
| mbuild (builds XED) | `components/mbuild/version`: moves only with remill |
| gflags | `components/gflags/version` |
| glog | `components/glog/version` |
| lifting-bits/sleigh | `components/sleigh/version`: moves only with remill |
| llvm22 (`libLLVM`, which remill links; the Mac's archive bundles the libcxx22 every image links) | `components/llvm22/version`, fetched by `build/fetch-llvm22.sh`, which selects one slice for each build and both for packaging |
| clang22 (compiles remill and its semantics; on a Mac its `clang.cfg` links parts of Recaulk into `remill-lift`, as it did into llvm22 and libcxx22) | `components/clang22/version` |
| libcxx22 for Linux, whose shared libraries the Linux `remill-lift` links | `components/clang22/version`: one release makes both |
| llvm-project (Linux builds only: the static libc++ of a spec compiler that only the build runs) | `components/clang22/llvm-project`: the LLVM release clang22 is built from and its tarball's SHA-256, moved by hand with it; shipyard's `fetch_host_libcxx.sh` refuses any other |
| ubuntu 22.04 (what the Linux archive is built in) | `build/linux/base-image`: its digest |
| ninja (CI only: the 10.9 acceptance job builds `tests/test-consumer.sh`'s programs with it) | `components/ninja/version` |
| GoogleTest (tests only: `tests/test-x86-suite.sh`'s programs hold it, and nothing that ships does) | `components/googletest/version`, fetched by `build/build-x86-tests.sh` |
| Ghidra 10.3-dev, at the commit sleigh's `src/setup-ghidra-source.cmake` names for its `HEAD` type | `components/ghidra/version`: moves only with sleigh |

## sleigh and Ghidra

remill builds sleigh as `HEAD`, so this does too. remill's Ghidra patches do not all apply to the 10.2.3
of sleigh's `stable` type. Measured on Ghidra `4ed65cc0` with sleigh's 8 `src/patches/stable/` applied,
running `patch -p1 -E -F 0 -N -t -s -V none < P` for each P in remill's `dependencies/sleigh_patches/`:
10 of 13 applied, and `0007-ARMTHUMBinstructions`, `0009-ppc_instructions` and `0013-ia` failed.

sleigh exposes no option of its own for an already-fetched Ghidra, and needs no patch for one: CMake's
`FETCHCONTENT_SOURCE_DIR_GHIDRASOURCE` makes it use the fetched tree without cloning or `git am`, and
`GIT_EXECUTABLE=/usr/bin/false` satisfies its `find_package(Git REQUIRED)` on a host with no git.

So `patches/ghidra/` holds the patches upstream would have applied, as byte-identical copies:

- `01-*`: sleigh's `src/patches/HEAD/`
- `02-*`: remill's `dependencies/sleigh_patches/`

When a sleigh or remill bump changes them, refresh `patches/ghidra/` by hand;
`tests/test-fetch-upstreams.sh` fails until it matches.

## Tracking

Renovate (`.github/renovate.json`) moves remill, gflags, glog, googletest, llvm22, clang22, ninja and the
digest of ubuntu 22.04; `tests/test-renovate-config.sh` checks what it reads. sleigh, XED and mbuild move only with remill, which
names them (its `CMakeLists.txt` and `dependencies/xed.cmake`), and Ghidra only with sleigh, which names
it (`src/setup-ghidra-source.cmake`). This build takes its own trees whatever those files say, so
`build/fetch-upstreams.sh` stops it when a pin and its parent disagree.

XED is not tracked because a newer one can build and be wrong. remill v6.0.1 looks an instruction's
semantics up at run time as `ISEL_` plus XED's iform name (`lib/Arch/X86/Arch.cpp`, `InstructionFunctionName`;
`lib/BC/InstructionLifter.cpp`, `GetInstructionFunction`), and a name it does not find lifts as
unsupported: a renamed iform compiles and loses its semantics.

Renovate cannot compute a source's `SHA256`, nor read what remill and sleigh name, so
`build/pin-sources.sh` does both. On a push to a Renovate branch, `.github/workflows/pins-bot.yml` runs
its `fill` in a job that can only read, and commits the answer in one that reads nothing from upstream.
`fill` fails when it cannot tell what a parent names, and `release.yml`'s required `pins` job fails while
it still has an answer, so a pull request that leaves a pin wrong cannot merge. By hand, on a branch:
`sh build/pin-sources.sh fill origin/main`, then `apply` with what it prints.

## LLVM and the C++ runtime

remill and `libLLVM.dylib` pass each other std objects, so each process may hold one libc++: libcxx22's
`libc++.1.dylib`. `build/build-remill.sh` links it by path, and `build/check-images.sh` fails the build
on an image that carries or loads another. Nothing strips the images: that check reads their local
symbols. Images find llvm22 and libcxx22 through `@loader_path` rpaths, first in remill's own `deps/`,
where the standalone archive bundles them, then as siblings of its prefix, where the pkg requires them.
The same images serve both.

A program that links remill's static libraries needs the same libc++, and clang22's default link would
give it a private one. So on a Mac, `find_package(remill)` puts these on whatever links `remill`:

- `-nostdlib++`, and `--ld-path=<clang22>/bin/ld64.lld` in place of clang22's `portable-ld`, which adds
  the private copy, before 22.1.8-mavericks.52 even to a link that names libcxx22's;
- libcxx22's `libc++.1.dylib`, from `REMILL_LIBCXX22_DIR` (a prefix holding `lib/libc++.1.dylib`),
  else remill's `deps/libcxx22`, else the `libcxx22` beside its prefix. It stops when none has one.

XED, gflags, glog and sleigh ship with remill, and the config takes those copies, so `remill_DIR` and
`LLVM_DIR` are all a project sets.

A program that also links a library bringing plain `-lc++` still loads two libc++s, `/usr/lib`'s being the
second: the config cannot prevent that, and `build/check-images.sh` refuses the image.

Rpaths are the program's own job: it must reach `libLLVM.dylib` and `libc++.1.dylib`. For a product
installed beside remill, with its images in `bin/` or `lib/`:

    -DCMAKE_BUILD_WITH_INSTALL_RPATH=ON
    "-DCMAKE_INSTALL_RPATH=@loader_path/../../llvm22/lib;@loader_path/../../libcxx22/lib"

`tests/test-consumer.sh` builds and runs such a program.

## Linux archive

`remill-<V>-linux-x86_64.tar.gz` holds what the pkg does, for x86_64 Linux: `remill-lift`, the static
libraries, headers and CMake config, and the semantics and specs. shipyard's `install-products.sh` lays it at
`/usr/local/mavergreen/remill`, beside the Linux archives of llvm22 and libcxx22, which its `mavergreen.plist`,
the pkg's own, requires. It bundles neither: that is a standalone archive's job, and a host archive is a
product's prefix (shipyard's conventions, "Host archives").

It has no Mac files, though llvm22's Linux archive does. llvm22 keeps its Linux files in a directory of their
own; remill's are at `bin/` and `lib/`, where its RUNPATH contract puts them and where the pkg has the Mac's of
the same names. A Linux host that builds a Mac program with remill takes the Mac's standalone archive
(`fetch_product_tar.sh --platform macos-universal remill <V> DIR`).

- **How it is built.** `build/build-linux-container.sh` runs `build/build.sh --arch linux-x86_64` in the ubuntu
  22.04 that `build/linux/` describes. The compiler is clang22 with `--no-default-config`, since its
  `clang.cfg` is for Macs, and `-mcx16`; the runtime and unwinder are libgcc's (`build/linux-env.sh`).
- **What it needs.** glibc 2.34, which is libcxx22's floor. Each image's RUNPATH is
  `$ORIGIN/../../llvm22/x86_64-unknown-linux-gnu/lib:$ORIGIN/../../libcxx22/lib/x86_64-unknown-linux-gnu`, and it
  needs no library but `libLLVM`, `libc++.so.1`, `libc++abi.so.1`, glibc's and libgcc_s.
  `build/check-images-linux.sh` checks all of that, and that no image has a libc++ of its own and no file names a
  directory of the build.
  At startup, `remill-lift` uses `/proc/self/exe` to locate the sibling llvm22 and checks that
  the loaded LLVM is the same file as its `lib/libLLVM.so`. If the check fails, install llvm22
  beside remill and remove any conflicting LLVM from `LD_LIBRARY_PATH`.
- **What is the Mac's.** The semantics, the specs, the headers and the licences are the same bytes as the
  pkg's: `build/package-linux.sh` compares them, and stops when one differs. The one exception is glog's
  `export.h`, which CMake writes, with a comment that depends on its version.
- **How a program uses it.** Compile with clang22 and `--no-default-config`, link with
  `-fuse-ld=lld --ld-path=<clang22>/bin/ld.lld -rtlib=libgcc --unwindlib=libgcc -nostdlib++`, and configure with:

      -Dremill_DIR=/usr/local/mavergreen/remill/lib/cmake/remill
      -DLLVM_DIR=/usr/local/mavergreen/llvm22/x86_64-unknown-linux-gnu/lib/cmake/llvm

  Name `LLVM_DIR`: a search of `/usr/local/mavergreen/llvm22` finds the Mac's config first. `find_package(remill)`
  puts on whatever links `remill` libcxx22's headers in place of the compiler's, `-mcx16`, `-nostdlib++`, and both
  of libcxx22's shared libraries by path (`build/remill-config-linux.cmake`); it finds libcxx22 as on a Mac. A
  RUNPATH that reaches both products is the program's own job, as rpaths are there.

`tests/test-linux-archive.sh` unpacks the archive at a new path beside llvm22 and libcxx22 and runs the tests
there. The release workflow then has shipyard's clean Linux guest unpack it beside the published llvm22 and
libcxx22, and run `tests/smoke-linux.sh`.

## Building the Mac slice on Linux

The release builds each Mac architecture separately with `build/build.sh --arch`. The Intel slice
targets 10.9 with the 10.9 SDK and the arm64 slice targets macOS 11 with the 11.3 SDK.
`build/merge-slices.sh` checks each executable and its C++ runtime before and after merging.
The static libraries also carry both architectures. Headers, semantics, processor specifications and
CMake files must match byte for byte. The installer slims programs in `bin/` on Intel Macs and
keeps both slices of the libraries for cross-compilation. The standalone archive keeps both throughout.
Mavericks can build the Intel slice alone. The release tests the package on 10.9.5 and macOS 26.
Runtime compatibility on macOS 11 through 15 is UNVERIFIED.

- `build/darwin-env.sh` takes clang22 and the SDK from shipyard's `cc-env.sh` on every host, and off a Mac
  has CMake cross-compile through shipyard's `MavericksToolchain.cmake`;
- `build/build-sleigh.sh` first builds sleigh's spec compiler for the host, from the same sources, with clang22
  and the static libc++ that shipyard's `fetch_host_libcxx.sh` builds, to compile the specs.
  `SLEIGH_EXECUTABLE` names one to use instead, whose specs may differ: how the compiler rounds a double
  decides ties between a spec's decision trees. A fused multiply-add rounds otherwise, and compilers emit one
  where the CPU they compile for has it, so this one is built with `-ffp-contract=off`. Measured with clang22 on
  x86_64 Linux: the six specs that ship are the same bytes (`sha1sum`) with and without that flag. With
  `-march=x86-64-v3` and not the flag, `AARCH64.sla`, `ARM8_le.sla`, `x86.sla` and `x86-64.sla` differ, and with
  both none does. The runner's g++ made the spec compiler of releases to 6.0.1-mavericks.5, whose four are the fused
  ones (`x86.sla`'s SHA-1 begins `ae89f0e8` there, `76997f5e` now); g++ 15.2 with `-march=x86-64-v3` gives the same.
  Both sets decode alike: 1.5 million random inputs each of x86, x86-64 and AArch64 gave the same assembly and
  p-code, and so did ARM and Thumb in 102 of 120 runs. The program that compared them crashed in the other 18, as it
  does comparing either set with itself;
- clang22's own clang links the semantics, on every host (`patches/remill/0014-*`). llvm22's `llvm-link` is
  a Mac program, and clang22 22.1.8-mavericks.51's Linux archive has none;
- `build/build-deps.sh` tells mbuild the target's OS and CPU, which it otherwise takes from the host.
  `patches/mbuild/0001-*` has it list files in one order on every host, since that order is the order of
  `libxed.a`.

`build/stage-deps.sh` fixes the one line of the exported CMake configs that depends on the CMake version.
Compare two stages with shipyard's `build-equivalence.sh`: Linux Mint's and 10.9's hold the same bytes in
every file. The tests run on Linux too, up to the point where they would run a Mac program, and exit 77
there. By default they test the Mac slice on every host; `linux-x86_64`, the Linux archive's, is an argument. The release
workflow (`.github/workflows/release.yml`) holds that run to the 15 skips `tests/expected-skips-linux`
lists, then installs the package it built on Mac OS X 10.9 and runs 9 of those tests against it there:
`smoke-mavericks`, `test-llvm-versions-agree`, `test-gaps`, `test-lifted-code`, `test-atomics`,
`test-avx2-to-core2`, `test-consumer`, `test-relocated` and `test-x86-suite`. `test-linux-archive` and
`smoke-linux` run in jobs of their own. The other 4,
`test-darwin-slices`, `test-deps`, `test-sleigh` and `test-remill-build`, build from source, and no release
runs their last steps, which run what they built: those run only when someone runs the suite on an x86_64 Mac.

## Testing the lifted code

`tests/test-x86-suite.sh` runs x86 machine code natively and as remill lifts it, from every combination of
the flags, and compares the registers, flags and stack each leaves. The tests are remill's own `tests/X86`
and those `tests/x86-suite/gen-tests.py` writes; `patches/remill/0022-*` says what each did, since GoogleTest
passes one that did nothing. `tests/x86-suite/expected` names, with the reason, each test that fails and each
that tests nothing on a CPU without some feature. Any other failure, an expected one that passes, a pass that
tested nothing, and a missing test each fail the run.

The release workflow runs the native x86 comparisons twice: on Mac OS X 10.9, with the Mac's remill, and on Linux, with the Linux
archive's. Both lift with the same semantics.

On Apple Silicon, `modern-smoke` installs the package and runs the arm64 programs. It compares
the IR from `remill-lift` with the Linux program's IR for the same Mac target and 113 x86 instructions.
For the larger suite, Linux records four of 128 flag settings per input and compiles the lifted
instructions for arm64. The Mac checks the installed semantics and runs the compiled code against
that recording. Tests requiring x87 arithmetic or inline x86 assembly are excluded explicitly in
`tests/x86-suite/expected-arm64`. The replay counts quiet NaNs that differ only in sign in the
destination lanes. It requires each affected test to match its recorded count. The threaded atomic
tests run lifted code against lifted code there.

LLVM leaves open what converting a NaN
or a number out of range to an integer gives, and AArch64 gives another integer than x86. So the programs
make each such conversion in the lifted tests do what AArch64's does (`patches/remill/0025-*`), and a
semantics that relies on x86's fails on x86 too.

`tests/test-lifted-code.sh` checks what lifted instructions compile to: that PSHUFB, PAVGB, PAVGW, PMADDWD and
PMADDUBSW, whose semantics compute on whole vectors (`patches/remill/0026-*`), become vector instructions, not
code that takes one element at a time. It checks AArch64 code too where clang22 can make it: the Mavericks build cannot,
and Linux's can, so the Linux archive's run must.

`tests/test-atomics.sh` runs every instruction that a processor makes atomic on memory on two threads at once,
over the same memory, lifted against lifted, against native and native against native. XADD and the CMPXCHG
family change memory in one access of their own (`patches/remill/0029-*`), so they must lose nothing even when
`__remill_atomic_begin` and `__remill_atomic_end` do nothing. **The others are atomic only if whoever runs the
lifted code makes those two keep out every other access to that memory**, ordinary stores and native code
included, which a lock that only the two take does not: XCHG, and with LOCK ADD, SUB, ADC, SBB, AND, OR, XOR,
INC, DEC, NEG, NOT, BTS, BTR and BTC, read memory, compute and write it back between the two. For them the test
takes such a lock, and runs no other access beside them.

**AVX, AVX2, FMA, BMI and the like are recorded on Linux for replay on Apple Silicon, and only if the runner's CPU has them.** The
release workflow's 10.9 guest has SSE4 but no AVX, so there the `amd64` semantics are checked and the `amd64_avx`
ones are not. The Linux run checks both on a CPU with AVX; on one without it, the test runs the others and says
so. `tests/test-linux-archive.sh` then prints a `::warning::`, which GitHub shows on the run's page, naming each
feature the CPU lacks and how many tests that left with nothing to do. A test that asks CPUID for its feature,
as those of POPCNT, LZCNT, TZCNT and most of BMI do, tests nothing where the CPU does not report it. One that
does not ask, of SSE4.2, MOVBE, MULX, AVX2 or FMA, tests nothing where the CPU refuses the instruction. The
guest reports SSE4.2 and none of the rest, but may run MOVBE and MULX all the same, and then their tests must
pass. `expected` lists them all.

A test has to run to be lifted, and a Mac's only on a Mac. So for Mavericks, on Linux `build/build-x86-tests.sh` builds the
programs that lift and compare, and the Mac lifts the tests with the semantics of the remill installed there
and compiles the result. The programs carry the digests of the libraries and semantics they were built
beside, and the test refuses any other remill. In the release workflow they are an artifact of their own,
`remill-x86-tests`, which nothing publishes, and `tests/test-pkg.sh` refuses a package that holds GoogleTest.

## Files found at run time

remill reads semantics (`remill/22/semantics/*.bc`) and compiled Sleigh specs (`sleigh/specfiles`) from
one share directory, and looks nowhere else (`patches/remill/0011-share-directory.patch`):

- by default, `../share` from the running executable, links resolved. That is `remill-lift`'s case, and
  that of a program shipped with a copy of remill's `share/`;
- else the one `remill::SetShareDirectory` names. A program installed anywhere else calls it before
  `remill::Arch::Get`, with `REMILL_SHARE_DIR`, which `find_package(remill)` defines as the absolute path
  of the share directory of the remill it found, or, when it goes to other machines, with a path relative
  to its own executable, such as `"../../remill/share"` for a product installed beside remill.

`remill-lift --semantics_dir` still names a directory of semantics to try first.

Of the 128 specs sleigh compiles (461 MB), the package has the 6 that remill's source names (68 MB);
`build/stage-deps.sh` reads the names from that source. No shipped file names a directory of the machine
that built it: `build/path-maps.sh` keeps them out of `__FILE__`, and `patches/remill/0012-*` and
`patches/sleigh/0001-*` out of the semantics and Sleigh's own library. `tests/test-relocated.sh` checks
that, and runs both layouts with the build trees out of reach.

## Versioning

- port

## Declared state

- upstream: UPSTREAM_VERSION
- remill: components/remill/version
- xed: components/xed/version
- mbuild: components/mbuild/version
- gflags: components/gflags/version
- glog: components/glog/version
- sleigh: components/sleigh/version
- ghidra: components/ghidra/version
- llvm22: components/llvm22/version
- clang22: components/clang22/version

## Trust

- trust: none: no X.509 path validation

## Conformance deviations

- macos-runner:release.yml:modern-smoke: installs the package and runs lifted x86 instructions natively on Apple Silicon, which the Linux jobs cannot do; exit: when the arm64 slice retires
- arm64:usr/local/mavergreen/remill/bin/remill-lift-22: developers on Apple Silicon lift Mavericks programs without translation; revisit if the native tool retires
- arm64:usr/local/mavergreen/remill/lib/*.a: clode builds baude on Apple Silicon against these static libraries to lift Mavericks programs; revisit if baude drops its native build

- pin:build/linux/base-image: the digest of the ubuntu 22.04 the Linux archive is built in; Renovate moves it, and it ships with the next release instead of making one
- unlinked:build/linux/base-image: Docker Hub publishes no notes for an ubuntu 22.04 digest; the pin names the image
- standalone-install-name:*/libcxx22/lib/libc++abi.1.dylib: libcxx22 gives libc++abi the absolute install name of its installed copy, so that a process loads one libc++abi; the archive carries libcxx22's own bytes (revisit: with llvm22's deviation of the same name)
