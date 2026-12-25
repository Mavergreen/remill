# platform: host-agnostic
#   usage: . tests/lib/sibling-products.sh; sibling_products STAGE LLVM_PREFIX [LIBCXX22_PREFIX]
#          Sourced by tests. A shipped image finds llvm22 and libcxx22 only through rpaths relative to
#          itself, as siblings of remill's own prefix under /usr/local/mavergreen. This gives STAGE the
#          same siblings, as links beside it, so the image under test runs exactly as shipped.
#          LIBCXX22_PREFIX defaults to the libcxx22 LLVM_PREFIX bundles. One that bundles none (Linux's
#          static one) needs none, and gets none. Real directories already there stay.
sibling_products() {
  _sc="${3:-$2/deps/libcxx22}"
  [ -d "$_sc/lib" ] || return 0
  _sp="$(cd "$(dirname "$1")" && pwd)" || return 1
  for _so in "llvm22 $2" "libcxx22 $_sc"; do
    [ ! -d "$_sp/${_so%% *}" ] || [ -L "$_sp/${_so%% *}" ] || continue
    rm -f "$_sp/${_so%% *}"
    ln -s "${_so#* }" "$_sp/${_so%% *}"
  done
}
