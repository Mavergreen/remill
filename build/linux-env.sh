# platform: host-agnostic -- its function runs on x86_64 Linux alone
#   usage: . build/linux-env.sh; linux_env slice|tool
#          darwin-env.sh's peer, sourced by build scripts and tests that define ROOT and die(). Sets and
#          exports CC, CXX, CFLAGS, CXXFLAGS and LDFLAGS, sets AR, RANLIB and CMAKE, and names libc++'s
#          prefix in libcxx_dir. The compiler is the clang22 components/clang22 pins, with nothing of its
#          clang.cfg, which is for Macs. Its Linux archive has no compiler-rt and no libc++ for Linux, so the
#          runtime and the unwinder are this host's libgcc, and libc++ is
#          - for `slice`, what ships: libcxx22's Linux archive, its two shared libraries by full path. It is
#            LIBCXX22_PREFIX, by default the libcxx22 beside the llvm22 that LLVM_PREFIX is in, where
#            fetch-llvm22.sh puts it and where it is installed. An image finds it through a RUNPATH that is
#            its own to set; libcxx_rpath is the flag for one that only runs here;
#          - for `tool`, a program that only this build runs: the static one fetch_host_libcxx.sh makes.
linux_env() {
  [ "$(uname -s)/$(uname -m)" = Linux/x86_64 ] || die "linux-x86_64 needs an x86_64 Linux host"
  CMAKE_GENERATOR=Ninja # as darwin-env.sh has it, so no build needs make
  export CMAKE_GENERATOR
  . "$ROOT/build/msc.sh"
  CMAKE="$(command -v shipyard-cmake)" || die "no shipyard-cmake on PATH"
  _cl="$(sh "$SHIPYARD/fetch_clang22.sh" "$ROOT/components/clang22")" || die "no clang22"
  _t=x86_64-unknown-linux-gnu
  CC="$_cl/bin/clang" CXX="$_cl/bin/clang++" AR="$_cl/bin/llvm-ar" RANLIB="$_cl/bin/llvm-ranlib"
  CFLAGS="--no-default-config --target=$_t -mcx16 -fPIC"
  case "$1" in
    slice)
      [ -n "${LLVM_PREFIX:-}${LIBCXX22_PREFIX:-}" ] || die "LLVM_PREFIX must name fetch-llvm22.sh's llvm22"
      libcxx_dir="$(cd "${LIBCXX22_PREFIX:-$LLVM_PREFIX/../../libcxx22}" 2> /dev/null && pwd)" \
        || die "no libcxx22 at ${LIBCXX22_PREFIX:-$LLVM_PREFIX/../../libcxx22}"
      _i="-isystem $libcxx_dir/include/$_t/c++/v1 -isystem $libcxx_dir/include/c++/v1"
      _l="$libcxx_dir/lib/$_t/libc++.so.1 $libcxx_dir/lib/$_t/libc++abi.so.1"
      libcxx_rpath="-Wl,-rpath,$libcxx_dir/lib/$_t" ;;
    tool)
      libcxx_dir="$(sh "$SHIPYARD/fetch_host_libcxx.sh" "$ROOT/components/clang22" "$_cl" | tail -n 1)"
      _i="-isystem $libcxx_dir/include/c++/v1"
      _l="$libcxx_dir/lib/libc++.a $libcxx_dir/lib/libc++abi.a"
      libcxx_rpath= ;;
    *) die "linux_env takes slice or tool, not '$1'" ;;
  esac
  for _f in $_l; do [ -f "$_f" ] || die "libc++ has no $_f"; done
  CXXFLAGS="$CFLAGS -nostdinc++ $_i"
  LDFLAGS="-fuse-ld=lld --ld-path=$_cl/bin/ld.lld -rtlib=libgcc --unwindlib=libgcc -nostdlib++ $_l -pthread"
  export CC CXX CFLAGS CXXFLAGS LDFLAGS
}
