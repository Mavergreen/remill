# Remill for Mavericks

[Remill](https://github.com/lifting-bits/remill) for Intel Macs running Mac OS X 10.9.5 or later,
Apple Silicon Macs running macOS 11 or later, and x86_64 Linux with glibc 2.34 or later.

The Mac installer requires the llvm22 and libcxx22 packages. The standalone
`remill-<version>-macos-universal.tar.gz` includes both runtimes. On Linux, install
the llvm22 and libcxx22 archives alongside Remill as described in [INGREDIENTS.md](INGREDIENTS.md#linux-archive).

## How to use

```sh
remill-lift --arch amd64 --bytes 4801d8 --ir_out /dev/stdout
```

## Differences from upstream

- `remill-lift` exits 1 and writes no output when it meets an instruction it cannot decode or has no
  semantics for, and says which. Upstream's exits 0 and writes code that ends in a call of
  `__remill_error`.
- remill finds its semantics and processor specifications only in `../share` from the running program, or
  in the directory the program gives `remill::SetShareDirectory`. `remill-lift --semantics_dir` names a
  directory of semantics to try first.
- It lifts two more SSE4.1 instructions, `ROUNDSD` and `PMINUW`.

The changes are in [patches/remill](patches/remill).

## Known limits

- Many SSE4.1 instructions are still refused, among them close relatives of those two: `ROUNDSS`,
  `ROUNDPD`, `ROUNDPS`, `PMINUD`, `PMINSB`, `PMINSD`, `PMAXUW`, `PMAXUD`, `PMAXSB` and `PMAXSD`.
  `VROUNDSD`, the AVX form of `ROUNDSD`, is refused too.
- `--arch sparc64` aborts, and `--arch sparc32` refuses even `ADD`. `--arch sparc32_sleigh` lifts it, but
  crashes on a branch whose delay slot it cannot decode or has no semantics for.
