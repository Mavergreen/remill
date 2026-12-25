/* Runs remill's lift of one gap fixture, lowered for Core 2, against the fixture's own native
   SSE4.1 code, and compares their outputs bit for bit. Compile with -DLIFTED=<the lifted
   function's name> -DENTRY=<the address it was lifted at> -DNATIVE=<the fixture's function> and one of:
     -DGAP_ROUNDSD  round_sd_all (roundsd.c) or round_sd_all_mem (roundsd-mem.c): every rounding-mode immediate over
                    halves, negatives, signed zeros, values past 2^52, infinities, NaNs and
                    pseudo-random doubles, all 128 bits of each result, NaNs included.
     -DGAP_PMINUW   min_epu16 (pminuw.c) or min_epu16_mem (pminuw-mem.c): 128-bit operands, with lanes that tell
                    unsigned from signed minimum, and pseudo-random lanes.
   Every fixture takes (out, a, b) in RDI, RSI and RDX and returns.

   remill's lifted code takes (State *, pc, Memory *) and reaches memory and control flow only
   through __remill_* intrinsics, which this file supplies over flat host memory: a lifted address
   is a host pointer. */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#if !defined(LIFTED) || !defined(ENTRY) || !defined(NATIVE)
#error "compile with -DLIFTED=<lifted function name> -DENTRY=<its address> -DNATIVE=<native function>"
#endif

/* Byte offsets in remill v6.0.1's x86 State, as in verify-lowered.c, which says how they were
   measured. The test checks the lifted IR still puts RSP and RIP here. */
#define STATE_SIZE 3504
#define OFF_RDX 2264
#define OFF_RSI 2280
#define OFF_RDI 2296
#define OFF_RSP 2312
#define OFF_RIP 2472

typedef struct Memory Memory;
extern Memory *LIFTED(void *state, uint64_t pc, Memory *mem);

#define READ(n, t) \
  t __remill_read_memory_##n(Memory *m, uint64_t a) { \
    t v; memcpy(&v, (const void *)(uintptr_t)a, sizeof v); (void)m; return v; }
#define WRITE(n, t) \
  Memory *__remill_write_memory_##n(Memory *m, uint64_t a, t v) { \
    memcpy((void *)(uintptr_t)a, &v, sizeof v); return m; }
READ(8, uint8_t) READ(16, uint16_t) READ(32, uint32_t) READ(64, uint64_t)
READ(f32, float) READ(f64, double)
WRITE(8, uint8_t) WRITE(16, uint16_t) WRITE(32, uint32_t) WRITE(64, uint64_t)
WRITE(f32, float) WRITE(f64, double)

static int returns;
static uint64_t returned_to;

Memory *__remill_function_return(void *state, uint64_t pc, Memory *m) {
  (void)state;
  returns++;
  returned_to = pc;
  return m;
}

/* Any other way out of the lifted trace means it did not run to its return. */
static void left_by(const char *how, uint64_t pc) {
  fprintf(stderr, "the lifted code left by %s at 0x%llx, not by returning\n", how,
          (unsigned long long)pc);
  exit(1);
}
#define EXIT(name, how) \
  Memory *name(void *s, uint64_t pc, Memory *m) { (void)s; (void)m; left_by(how, pc); return 0; }
EXIT(__remill_jump, "a jump")
EXIT(__remill_function_call, "a call")
EXIT(__remill_missing_block, "a missing block")
EXIT(__remill_error, "an error")

#define RETURN_ADDRESS 0x5eed5eed5eedULL

static void set(unsigned char *s, int off, uint64_t v) { memcpy(s + off, &v, 8); }
static uint64_t get(const unsigned char *s, int off) { uint64_t v; memcpy(&v, s + off, 8); return v; }

/* Runs the lifted code once on (out, a, b); 0 if it returned normally. */
static int run_lifted(void *out, const void *a, const void *b) {
  static unsigned char state[STATE_SIZE];
  static uint64_t stack[64];
  uint64_t *sp = &stack[32];
  memset(state, 0, sizeof state);
  *sp = RETURN_ADDRESS;
  set(state, OFF_RDI, (uint64_t)(uintptr_t)out);
  set(state, OFF_RSI, (uint64_t)(uintptr_t)a);
  set(state, OFF_RDX, (uint64_t)(uintptr_t)b);
  set(state, OFF_RSP, (uint64_t)(uintptr_t)sp);
  set(state, OFF_RIP, ENTRY);
  returns = 0;
  LIFTED(state, ENTRY, NULL);
  if (returns != 1 || returned_to != RETURN_ADDRESS) {
    fprintf(stderr, "%d returns, to 0x%llx\n", returns, (unsigned long long)returned_to);
    return 1;
  }
  if (get(state, OFF_RSP) != (uint64_t)(uintptr_t)(sp + 1)) {
    fprintf(stderr, "RSP is not just past the return address\n");
    return 1;
  }
  return 0;
}

static uint64_t rng = 0x9e3779b97f4a7c15ULL;
static uint64_t next(void) {
  rng ^= rng << 13; rng ^= rng >> 7; rng ^= rng << 17;
  return rng;
}

#if defined(GAP_ROUNDSD)

extern void NATIVE(double out[8], const double a[2], const double b[2]);

static uint64_t bits(double d) { uint64_t u; memcpy(&u, &d, 8); return u; }
static double dbl(uint64_t u) { double d; memcpy(&d, &u, 8); return d; }

static const double specials[] = {
  0.5, 1.5, 2.5, 3.5, 0.25, 0.75, 1.0, 2.0, 0.49999999999999994, 4503599627370495.5,
  4503599627370496.0 /* 2^52 */, 4503599627370497.0, 9007199254740992.0 /* 2^53 */,
  9007199254740994.0, 1e300, 1.7976931348623157e308, 2.2250738585072014e-308, 5e-324, 123.456,
};

/* Rounds x, as b[0], in every mode. a[1], which each result's high lane must keep, and b[1],
   which none may use, are fractions in (-128, 128), so rounding either would show. */
static int check(double x) {
  double a[2], b[2], want[8], got[8];
  int k;
  a[0] = (double)(int64_t)(next() % 4096) / 16.0 - 128.0 + 1.0 / 3.0;
  a[1] = (double)(int64_t)(next() % 4096) / 16.0 - 128.0 + 1.0 / 3.0;
  b[0] = x;
  b[1] = (double)(int64_t)(next() % 4096) / 16.0 - 128.0 + 1.0 / 7.0;
  NATIVE(want, a, b);
  memset(got, 0xa5, sizeof got);
  if (run_lifted(got, a, b)) return 1;
  for (k = 0; k < 8; k++) {
    uint64_t w = bits(want[k]), g = bits(got[k]);
    if (w != g) {
      fprintf(stderr, "roundsd imm %d of %.17g (0x%016llx), %s lane: native 0x%016llx, lifted"
              " 0x%016llx\n", k / 2, x, (unsigned long long)bits(x), (k & 1) ? "high" : "low",
              (unsigned long long)w, (unsigned long long)g);
      return 1;
    }
  }
  return 0;
}

int main(void) {
  int inputs = 0, i;
  size_t s;
  for (s = 0; s < sizeof specials / sizeof specials[0]; s++) {
    if (check(specials[s]) || check(-specials[s])) return 1;
    inputs += 2;
  }
  {
    /* Signed zeros, infinities, quiet NaNs of each sign and with a payload, and signalling
       NaNs of each sign. */
    static const uint64_t raw[] = { 0, 0x8000000000000000ULL, 0x7ff0000000000000ULL,
                                    0xfff0000000000000ULL, 0x7ff8000000000000ULL,
                                    0xfff8000000000000ULL, 0x7ff8000000000005ULL,
                                    0x7ff0000000000001ULL, 0xfff0000000000001ULL };
    for (s = 0; s < sizeof raw / sizeof raw[0]; s++, inputs++)
      if (check(dbl(raw[s]))) return 1;
  }
  for (i = 0; i < 512; i++, inputs++) {
    /* Even i: quarters and random fractions in (-64, 64), where the modes differ most.
       Odd i: random bit patterns of every exponent. */
    uint64_t r = next();
    double x = (i & 1) ? dbl(r) : (double)(int64_t)(r % 512) / 4.0 - 64.0 +
               ((i & 2) ? (double)(r >> 40) / 16777216.0 : 0.0);
    if (check(x)) return 1;
  }
  printf("%d inputs, 4 rounding modes each, all 128 bits equal to native", inputs);
  return 0;
}

#elif defined(GAP_PMINUW)

extern void NATIVE(uint16_t out[8], const uint16_t a[8], const uint16_t b[8]);

static int check(const uint16_t a[8], const uint16_t from[8]) {
  _Alignas(16) uint16_t b[8]; /* a legacy SSE memory operand must be aligned */
  uint16_t want[8], got[8];
  int k;
  memcpy(b, from, sizeof b);
  NATIVE(want, a, b);
  memset(got, 0xa5, sizeof got);
  if (run_lifted(got, a, b)) return 1;
  for (k = 0; k < 8; k++)
    if (want[k] != got[k]) {
      fprintf(stderr, "pminuw lane %d of 0x%04x, 0x%04x: native 0x%04x, lifted 0x%04x\n", k, a[k],
              b[k], want[k], got[k]);
      return 1;
    }
  return 0;
}

int main(void) {
  /* Lanes where unsigned and signed minimum disagree, and the ends of the range. */
  static const uint16_t ea[8] = { 0x0000, 0xffff, 0x7fff, 0x8000, 0x8000, 0xffff, 0x0001, 0x1234 };
  static const uint16_t eb[8] = { 0xffff, 0x0000, 0x8000, 0x7fff, 0x8001, 0xfffe, 0x0001, 0xedcb };
  uint16_t a[8], b[8];
  int inputs = 0, i, k;
  if (check(ea, eb) || check(eb, ea)) return 1;
  inputs += 2;
  for (i = 0; i < 512; i++, inputs++) {
    for (k = 0; k < 8; k++) {
      uint64_t r = next();
      a[k] = (uint16_t)r;
      /* Every fourth vector shares a high byte across a and b, so close values meet too. */
      b[k] = (i & 3) ? (uint16_t)(r >> 16) : (uint16_t)((r & 0xff00) | ((r >> 16) & 0xff));
    }
    if (check(a, b)) return 1;
  }
  printf("%d input pairs of 8 lanes, all equal to native", inputs);
  return 0;
}

#else
#error "compile with -DGAP_ROUNDSD or -DGAP_PMINUW"
#endif
