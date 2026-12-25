/* Runs remill's lift of vec_add_i32 (tests/fixtures/avx2-add.c), lowered for Core 2, over every
   length from 0 to 1024 and checks each output element against a scalar reference computed here.
   It never runs the AVX2 original. Compile with -DLIFTED=<the lifted function's name>
   -DENTRY=<the address it was lifted at>.

   remill's lifted code takes (State *, pc, Memory *) and reaches memory and control flow only
   through __remill_* intrinsics, which this file supplies over flat host memory: a lifted address
   is a host pointer. */
#include <stdarg.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#if !defined(LIFTED) || !defined(ENTRY)
#error "compile with -DLIFTED=<lifted function name> -DENTRY=<its address>"
#endif

/* Byte offsets in remill v6.0.1's x86 State. Measured: a C++ file that includes the stage's
   <remill/Arch/X86/Runtime/State.h> and prints offsetof(State, gpr.rdi), gpr.rsi, gpr.rdx,
   gpr.rcx, gpr.rsp, gpr.rip and sizeof(State), built with `clang++ -std=c++17
   -DADDRESS_SIZE_BITS=64 -I<stage>/include`, printed 2296 2280 2264 2248 2312 2472 3504. */
#define STATE_SIZE 3504
#define OFF_RCX 2248
#define OFF_RDX 2264
#define OFF_RSI 2280
#define OFF_RDI 2296
#define OFF_RSP 2312
#define OFF_RIP 2472

typedef struct Memory Memory;
extern Memory *LIFTED(void *state, uint64_t pc, Memory *mem);

#define MAXN 1024
#define GUARD 8
static int32_t a[MAXN], b[MAXN], out[MAXN + GUARD];

/* What one call of the lifted code did to the arrays: accesses[write][log2(bytes)][array], and
   its bursts of 64-bit writes, each a run of back-to-back __remill_write_memory_64 calls at
   consecutive addresses in out. */
enum { IN_A, IN_B, IN_OUT, ELSEWHERE };
static long accesses[2][4][4];
static long burst, burst_end, bursts_128, bursts_other;

static int array_of(uint64_t p) {
  if (p >= (uintptr_t)a && p < (uintptr_t)(a + MAXN)) return IN_A;
  if (p >= (uintptr_t)b && p < (uintptr_t)(b + MAXN)) return IN_B;
  if (p >= (uintptr_t)out && p < (uintptr_t)(out + MAXN + GUARD)) return IN_OUT;
  return ELSEWHERE;
}
static void end_burst(void) {
  if (burst == 128) bursts_128++;
  else if (burst) bursts_other++;
  burst = 0;
}
static void saw(int write, int lg, uint64_t p) {
  int where = array_of(p);
  accesses[write][lg][where]++;
  if (write && lg == 3 && where == IN_OUT && (burst == 0 || (long)p == burst_end)) {
    burst += 8;
    burst_end = (long)p + 8;
  } else {
    end_burst();
  }
}

#define READ(n, lg) \
  uint##n##_t __remill_read_memory_##n(Memory *m, uint64_t a) { \
    uint##n##_t v; saw(0, lg, a); memcpy(&v, (const void *)(uintptr_t)a, sizeof v); (void)m; \
    return v; }
#define WRITE(n, lg) \
  Memory *__remill_write_memory_##n(Memory *m, uint64_t a, uint##n##_t v) { \
    saw(1, lg, a); memcpy((void *)(uintptr_t)a, &v, sizeof v); return m; }
READ(8, 0) READ(16, 1) READ(32, 2) READ(64, 3)
WRITE(8, 0) WRITE(16, 1) WRITE(32, 2) WRITE(64, 3)

/* remill's include/remill/Arch/Runtime/Intrinsics.h declares these as, e.g.,
   `bool __remill_flag_computation_zero(bool result, ...)` and `bool __remill_compare_eq(bool
   result)`: the first argument is the computed value, and these return it. */
bool __remill_flag_computation_zero(bool r, ...) { return r; }
bool __remill_flag_computation_sign(bool r, ...) { return r; }
bool __remill_flag_computation_carry(bool r, ...) { return r; }
bool __remill_flag_computation_overflow(bool r, ...) { return r; }
bool __remill_compare_eq(bool r) { return r; }
bool __remill_compare_neq(bool r) { return r; }
bool __remill_compare_ult(bool r) { return r; }
bool __remill_compare_ugt(bool r) { return r; }
bool __remill_compare_uge(bool r) { return r; }
uint8_t __remill_undefined_8(void) { return 0; }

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

/* Whether the n=1024 call ran the ymm loop and nothing else on the arrays. clang22's -mavx2 -O2
   vec_add_i32 does 32 iterations of 4 ymm loads from b, 4 vpaddd with ymm memory operands from a,
   and 4 ymm stores to out (objdump -d of the fixture). Measured by logging every intrinsic call:
   remill's lift reads each ymm of b as 4 __remill_read_memory_64 calls and each vpaddd operand as 8
   __remill_read_memory_32 calls, and writes the 4 stores as 16 back-to-back
   __remill_write_memory_64 calls, a 128-byte burst. The xmm loop's bursts are 16 bytes, and the
   scalar remainder reads and writes 32 bits per element. */
static int ran_ymm_loop(void) {
  long r64b = accesses[0][3][IN_B], r32a = accesses[0][2][IN_A], w64o = accesses[1][3][IN_OUT];
  long total = 0;
  int w, lg, where;
  for (w = 0; w < 2; w++)
    for (lg = 0; lg < 4; lg++)
      for (where = IN_A; where <= IN_OUT; where++) total += accesses[w][lg][where];
  if (r64b == 512 && r32a == 1024 && w64o == 512 && total == 2048 && bursts_128 == 32 &&
      bursts_other == 0)
    return 1;
  fprintf(stderr, "n=%d did not run the ymm loop alone: %ld 64-bit reads of b, %ld 32-bit reads of"
          " a, %ld 64-bit writes of out, %ld array accesses in all, %ld 128-byte and %ld other"
          " store bursts (want 512, 1024, 512, 2048, 32 and 0)\n", MAXN, r64b, r32a, w64o, total,
          bursts_128, bursts_other);
  return 0;
}

#define RETURN_ADDRESS 0x5eed5eed5eedULL

static uint64_t get(const unsigned char *s, int off) { uint64_t v; memcpy(&v, s + off, 8); return v; }
static void set(unsigned char *s, int off, uint64_t v) { memcpy(s + off, &v, 8); }

int main(void) {
  static uint64_t stack[64];
  unsigned char *state = calloc(1, STATE_SIZE);
  uint32_t x = 12345;
  size_t n, i;
  int calls = 0;

  if (state == NULL) return 2;
  for (i = 0; i < MAXN; i++) {
    /* Wrapping sums included: the operands span all of int32_t. */
    x = x * 1103515245u + 12345u; a[i] = (int32_t)x;
    x = x * 1103515245u + 12345u; b[i] = (int32_t)x;
  }
  for (n = 0; n <= MAXN; n++) {
    uint64_t *sp = &stack[32];
    memset(state, 0, STATE_SIZE);
    for (i = 0; i < MAXN + GUARD; i++) out[i] = (int32_t)0xdeadbeef;
    *sp = RETURN_ADDRESS;
    set(state, OFF_RDI, (uint64_t)(uintptr_t)out);
    set(state, OFF_RSI, (uint64_t)(uintptr_t)a);
    set(state, OFF_RDX, (uint64_t)(uintptr_t)b);
    set(state, OFF_RCX, (uint64_t)n);
    set(state, OFF_RSP, (uint64_t)(uintptr_t)sp);
    set(state, OFF_RIP, ENTRY);
    returns = 0;
    memset(accesses, 0, sizeof accesses);
    burst = bursts_128 = bursts_other = 0;
    LIFTED(state, ENTRY, NULL);
    end_burst();
    calls++;
    if (returns != 1 || returned_to != RETURN_ADDRESS) {
      fprintf(stderr, "n=%zu: %d returns, to 0x%llx\n", n, returns, (unsigned long long)returned_to);
      return 1;
    }
    if (get(state, OFF_RSP) != (uint64_t)(uintptr_t)(sp + 1)) {
      fprintf(stderr, "n=%zu: RSP is not just past the return address\n", n);
      return 1;
    }
    for (i = 0; i < MAXN + GUARD; i++) {
      int32_t want = i < n ? (int32_t)((uint32_t)a[i] + (uint32_t)b[i]) : (int32_t)0xdeadbeef;
      if (out[i] != want) {
        fprintf(stderr, "n=%zu: out[%zu] is %ld, want %ld\n", n, i, (long)out[i], (long)want);
        return 1;
      }
    }
    if (n == MAXN && !ran_ymm_loop()) return 1;
  }
  printf("%d lengths, up to %d elements, all equal; at %d, %ld 128-byte store bursts", calls, MAXN,
         MAXN, bursts_128);
  return 0;
}
