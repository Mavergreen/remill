# platform: host-agnostic
#   usage: . build/darwin-env.sh
#          Sourced by build scripts that define ROOT, arch (x86_64 or arm64) and die(). Exports
#          cc-env.sh's compilers and flags for the arch, from the clang22 components/clang22 pins, and
#          sets CMAKE, and cmake_arch, which every configure passes it. Off a Mac it also has CMake cross-compile, through shipyard's toolchain file,
#          which keeps the compilers above and names Darwin, the arch and the SDK. CMake drives the
#          ninja product, not make: Mac OS X 10.9's own /usr/bin/make is a stub for the Command Line
#          Tools' (`otool -L /usr/bin/make` lists /usr/lib/libxcselect.dylib). UNVERIFIED: what it does
#          with no tools installed.
CMAKE_GENERATOR=Ninja # before msc.sh, whose probe runs CMake
export CMAKE_GENERATOR
. "$ROOT/build/msc.sh"
env="$(sh "$SHIPYARD/cc-env.sh" --sh --arch "$arch" "$ROOT/components/clang22")" || die "cc-env.sh failed for $arch"
eval "$env"
# platform: LLVMConfig.cmake says what llvm22's arm64 slice is only to a configure for exactly arm64, and shipyard's
#           toolchain file, which reads no environment variable for this, else takes x86_64.
cmake_arch="-DCMAKE_OSX_ARCHITECTURES=$arch"
if [ "$arch" = arm64 ]; then
  # platform: cc-env.sh's arm64 compiles against the SDK's libc++ headers, for a program that links /usr/lib's.
  #           What links libLLVM links libcxx22's, whose headers are clang22's own.
  CXXFLAGS="$CFLAGS -nostdinc++ -isystem ${CXX%/bin/*}/include/c++/v1"
  export CXXFLAGS
fi
CMAKE="$(command -v shipyard-cmake)" || die "no shipyard-cmake on PATH"
command -v ninja > /dev/null || die "no ninja on PATH (install the ninja product)"
if [ "$(uname -s)" != Darwin ]; then
  CMAKE_TOOLCHAIN_FILE="$(cd "$SHIPYARD/.." && pwd)/MavericksToolchain.cmake"
  [ -f "$CMAKE_TOOLCHAIN_FILE" ] || die "shipyard has no $CMAKE_TOOLCHAIN_FILE"
  # platform: for a language with no compiler named, shipyard's toolchain file fetches its own
  #           clang22 pin, and does so again in every try_compile; cc-env.sh names none for these
  #           two.
  OBJC="$CC" OBJCXX="$CXX"
  export CMAKE_TOOLCHAIN_FILE OBJC OBJCXX
fi
