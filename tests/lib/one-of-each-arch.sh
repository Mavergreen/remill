# platform: host-agnostic
#   usage: . tests/lib/one-of-each-arch.sh; one_of_each_arch COMMAND...
#          Sourced by tests. Runs `COMMAND... ARCH BYTES PATTERN` for an arch of each kind that remill-lift
#          lifts: BYTES is one instruction for ARCH, and PATTERN, a basic regular expression, matches the
#          IR its lift must hold.
one_of_each_arch() {
  # platform: XED decodes x86 and remill's own decoder aarch64; the others load Sleigh specs. A
  #           lifted program counter's step is `add i64 %2, 3`, not an add of two registers.
  "$@" amd64 4801d8 'add i64 %[0-9]*, %'
  "$@" amd64_avx c5f458c2 'fadd'
  "$@" aarch64 2000028b 'add i64 %[0-9]*, %'
  "$@" aarch32 020081e0 'add i32 %[0-9]*, %'
  "$@" ppc 7c632214 'add i64 %[0-9]*, %'
  for _x in thumb2:8818 aarch64_sleigh:2000028b amd64_sleigh:4801d8 x86_sleigh:01d8 sparc32_sleigh:82004002; do
    "$@" "${_x%:*}" "${_x#*:}" 'add i[0-9]* %[0-9]*, %'
  done
}
