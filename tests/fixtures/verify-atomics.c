/* Runs remill's lift of atomics.c, and atomics.c's own native code, on two threads at once, and checks that what the
   two leave in memory and in their registers is what one after the other would. On another CPU, which runs no native
   x86 code, it runs the lift alone. Compile with -DLIFTED=<the lifted
   function's name> -DENTRY=<the address it was lifted at>.

   Each round is one instruction on each thread, on the same memory. Chance decides nothing: a thread that reads that
   memory by __remill_read_memory_*, outside an atomic region, waits there until the other has read it too or has
   finished. So an instruction that reads and then writes, with nothing to keep the other out, loses one of the two
   changes in its first round. One that is atomic cannot, however the threads run.

   remill's lifted code takes (State *, pc, Memory *) and reaches memory and control flow only through __remill_*
   intrinsics, which this file supplies over flat host memory: a lifted address is a host pointer. */
#include <pthread.h>
#include <sched.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "atomics.h"

#if !defined(LIFTED) || !defined(ENTRY)
#error "compile with -DLIFTED=<lifted function name> -DENTRY=<its address>"
#endif

/* Byte offsets in remill v6.0.1's x86 State, measured as verify-lowered.c's were. */
#define STATE_SIZE 3504
enum { RAX = 2216, RBX = 2232, RCX = 2248, RDX = 2264, RSI = 2280, RDI = 2296, RSP = 2312, R10 = 2376, R11 = 2392,
       RIP = 2472 };

typedef struct Memory Memory;
typedef unsigned __int128 uint128_t;
extern Memory *LIFTED(void *state, uint64_t pc, Memory *mem);

enum kind { XADD, XADD_PLAIN, CMPXCHG, CMPXCHG8B, CMPXCHG16B, XCHG, ADD, SUB, ADC, SBB, AND, OR, XOR, INC, DEC, NEG, NOT,
            BTS, BTR, BTC };
#define OP(kind, size, text) { kind, size, text },
static const struct op { enum kind kind; int size; const char *text; } ops[] = { WHOLE_OPS REGION_OPS };
#undef OP
#define OP(kind, size, text) +1
enum { WHOLE = 0 WHOLE_OPS, ALL = WHOLE REGION_OPS, ROUNDS = 1000 };

/* The memory both threads change, on a cache line of its own. */
static struct { _Alignas(64) uint128_t memory; char after[48]; } shared;

/* The registers an instruction here uses, but for RDI. */
struct regs { uint64_t rax, rbx, rcx, rdx, rsi, r10; };

/* What one thread does: `op` for every round, natively or lifted. */
static struct thread {
  _Alignas(64) int native;
  struct regs regs;
  uint64_t stack[64];
  unsigned char state[STATE_SIZE];
  volatile int has_read, done;
} threads[2];
static __thread struct thread *self;
static __thread int in_region;
static int op, regions;                /* 1 if atomic regions keep the other thread out; 0 if they do nothing */
static volatile int go, region_taken;  /* the round that both may start */

static void fail(const char *how, uint64_t pc) {
  fprintf(stderr, "%s: the lifted code left by %s at 0x%llx\n", ops[op].text, how, (unsigned long long)pc);
  exit(1);
}

static void saw_read(uint64_t a) {
  struct thread *other = &threads[self == threads];
  if (in_region || a < (uintptr_t)&shared.memory || a >= (uintptr_t)(&shared.memory + 1)) return;
  __sync_synchronize();
  self->has_read = 1;
  while (!other->has_read && !other->done) sched_yield();
}

Memory *__remill_atomic_begin(Memory *m) {
  if (regions) {
    while (!__sync_bool_compare_and_swap(&region_taken, 0, 1)) sched_yield();
    in_region = 1;
  }
  return m;
}
Memory *__remill_atomic_end(Memory *m) {
  if (regions) {
    in_region = 0;
    if (!__sync_bool_compare_and_swap(&region_taken, 1, 0)) fail("a region that never began", 0);
  }
  return m;
}

#define MEMORY(n) \
  uint##n##_t __remill_read_memory_##n(Memory *m, uint64_t a) { \
    uint##n##_t v = *(volatile uint##n##_t *)(uintptr_t)a; (void)m; saw_read(a); return v; } \
  Memory *__remill_write_memory_##n(Memory *m, uint64_t a, uint##n##_t v) { \
    *(volatile uint##n##_t *)(uintptr_t)a = v; return m; } \
  Memory *__remill_fetch_and_add_##n(Memory *m, uint64_t a, uint##n##_t *v) { \
    *v = __sync_fetch_and_add((uint##n##_t *)(uintptr_t)a, *v); return m; } \
  Memory *__remill_compare_exchange_memory_##n(Memory *m, uint64_t a, uint##n##_t *expected, uint##n##_t desired) { \
    *expected = __sync_val_compare_and_swap((uint##n##_t *)(uintptr_t)a, *expected, desired); return m; }
MEMORY(8) MEMORY(16) MEMORY(32) MEMORY(64)
Memory *__remill_compare_exchange_memory_128(Memory *m, uint64_t a, uint128_t *expected, uint128_t *desired) {
  *expected = __sync_val_compare_and_swap((uint128_t *)(uintptr_t)a, *expected, *desired); return m; }

uint8_t __remill_undefined_8(void) { return 0; }
#define FLAG(name) bool name(bool result, ...) { return result; }
FLAG(__remill_flag_computation_zero) FLAG(__remill_flag_computation_sign)
FLAG(__remill_flag_computation_overflow) FLAG(__remill_flag_computation_carry)
bool __remill_compare_eq(bool result) { return result; }
bool __remill_compare_neq(bool result) { return result; }

#define RETURN_ADDRESS 0x5eed5eed5eedULL
Memory *__remill_function_return(void *state, uint64_t pc, Memory *m) {
  (void)state;
  if (pc != RETURN_ADDRESS) fail("a return", pc);
  return m;
}
#define EXIT(name, how) \
  Memory *name(void *s, uint64_t pc, Memory *m) { (void)s; (void)m; fail(how, pc); return 0; }
EXIT(__remill_jump, "a jump")
EXIT(__remill_function_call, "a call")
EXIT(__remill_missing_block, "a missing block")
EXIT(__remill_error, "an error")

static void set(int off, uint64_t v) { memcpy(self->state + off, &v, 8); }
static uint64_t get(int off) { uint64_t v; memcpy(&v, self->state + off, 8); return v; }

static void run_lifted(struct regs *r) {
  uint64_t *sp = &self->stack[32];
  *sp = RETURN_ADDRESS;
  set(RAX, r->rax); set(RBX, r->rbx); set(RCX, r->rcx); set(RDX, r->rdx); set(RSI, r->rsi); set(R10, r->r10);
  set(RDI, (uintptr_t)&shared.memory); set(RSP, (uintptr_t)sp); set(R11, op + 1); set(RIP, ENTRY);
  LIFTED(self->state, ENTRY, NULL);
  if (get(RSP) != (uintptr_t)(sp + 1)) fail("a return with a wrong RSP", get(RSP));
  r->rax = get(RAX); r->rbx = get(RBX); r->rcx = get(RCX); r->rdx = get(RDX); r->rsi = get(RSI); r->r10 = get(R10);
}

static void run_native(struct regs *r) {
#ifdef __x86_64__
  register uint64_t r10 __asm__("r10") = r->r10;
  register uint64_t r11 __asm__("r11") = op + 1;
  /* The red zone, where a compiler may keep what it likes, is below RSP. */
  __asm__ volatile("lea -128(%%rsp), %%rsp; call atomics; lea 128(%%rsp), %%rsp"
                   : "+a"(r->rax), "+b"(r->rbx), "+c"(r->rcx), "+d"(r->rdx), "+S"(r->rsi), "+r"(r10), "+r"(r11)
                   : "D"(&shared.memory) : "memory", "cc");
  r->r10 = r10;
#else
  (void)r;
  abort();
#endif
}

static uint128_t low_bits(int size) { return size == 128 ? ~(uint128_t)0 : ((uint128_t)1 << size) - 1; }

/* What the instruction does to memory and to the registers, from a processor's manual. */
static void model(const struct op *o, uint128_t *memory, struct regs *r) {
  uint128_t mask = low_bits(o->size), old = *memory & mask, src = r->rsi & mask, now = old;
  uint128_t bit = (uint128_t)1 << (r->rsi % o->size);
  switch (o->kind) {
    case XCHG: now = src; break;
    case XADD: case XADD_PLAIN: case ADD: now = old + src; break;
    case SUB: now = old - src; break;
    case ADC: now = old + src + 1; break;
    case SBB: now = old - src - 1; break;
    case AND: now = old & src; break;
    case OR: now = old | src; break;
    case XOR: now = old ^ src; break;
    case INC: now = old + 1; break;
    case DEC: now = old - 1; break;
    case NEG: now = -old; break;
    case NOT: now = ~old; break;
    case BTS: now = old | bit; break;
    case BTR: now = old & ~bit; break;
    case BTC: now = old ^ bit; break;
    case CMPXCHG:
      r->r10 = old == (r->rax & mask);
      if (r->r10) now = src;
      else r->rax = (o->size == 32 ? 0 : r->rax & ~(uint64_t)mask) | (uint64_t)old;
      break;
    case CMPXCHG8B:
      r->r10 = old == ((r->rdx << 32) | (uint32_t)r->rax);
      if (r->r10) now = (r->rcx << 32) | (uint32_t)r->rbx;
      else { r->rax = (uint32_t)old; r->rdx = (uint64_t)old >> 32; }
      break;
    case CMPXCHG16B:
      r->r10 = old == (((uint128_t)r->rdx << 64) | r->rax);
      if (r->r10) now = ((uint128_t)r->rcx << 64) | r->rbx;
      else { r->rax = (uint64_t)old; r->rdx = (uint64_t)(old >> 64); }
      break;
  }
  if (o->kind == XCHG || o->kind == XADD || o->kind == XADD_PLAIN)
    r->rsi = (o->size == 32 ? 0 : r->rsi & ~(uint64_t)mask) | (uint64_t)old;
  *memory = (*memory & ~mask) | (now & mask);
}

/* The memory and the registers a round starts with. Every comparison starts out equal, so that one thread stores. */
static uint128_t start(int round, struct regs r[2]) {
  const struct op *o = &ops[op];
  uint128_t memory = ((uint128_t)0x8967452301efcdabULL << 64 | 0x1032547698badcfeULL) * (uint128_t)(2 * round + 1);
  int t;
  for (t = 0; t < 2; t++) {
    uint64_t x = (0x9e3779b97f4a7c15ULL + 0x123456789abcdefULL * (uint64_t)t) * (uint64_t)(2 * round + 1);
    r[t] = (struct regs){ (uint64_t)memory, x, ~x, 0, x, 0 };
    if (o->kind == CMPXCHG8B) { r[t].rax = (uint32_t)memory; r[t].rdx = (uint64_t)memory >> 32; }
    if (o->kind == CMPXCHG16B) r[t].rdx = (uint64_t)(memory >> 64);
    /* A bit for each thread, so that neither undoes or repeats the other's change. */
    if (o->kind == AND || o->kind == OR || o->kind == BTS || o->kind == BTR || o->kind == BTC) {
      int n = (round + t) % o->size;
      r[t].rsi = o->kind == AND ? ~((uint64_t)1 << n) : o->kind == OR ? (uint64_t)1 << n : (uint64_t)n;
    }
  }
  if (o->kind == AND || o->kind == BTR) memory = ~(uint128_t)0;
  if (o->kind == OR || o->kind == BTS) memory = 0;
  return memory;
}

static void turn(int round) {
  while (go < round) sched_yield();
  __sync_synchronize();
  if (self->native) run_native(&self->regs); else run_lifted(&self->regs);
  __sync_synchronize();
  self->done = 1;
}

static void *second_thread(void *unused) {
  int round;
  (void)unused;
  self = &threads[1];
  for (round = 1; round <= ROUNDS; round++) turn(round);
  return NULL;
}

static bool same(const struct regs *a, const struct regs *b) { return memcmp(a, b, sizeof *a) == 0; }

/* Returns how many of the rounds left what neither order of the two instructions does. */
static int check(int native0, int native1, int with_regions) {
  static const char *const names[] = { "lifted", "native" };
  pthread_t thread;
  int round, wrong = 0;
  regions = with_regions;
  threads[0].native = native0;
  threads[1].native = native1;
  self = &threads[0];
  go = 0;
  if (pthread_create(&thread, NULL, second_thread, NULL)) { perror("pthread_create"); exit(1); }
  for (round = 1; round <= ROUNDS; round++) {
    struct regs first[2], order[2][2];
    uint128_t memory = start(round, first), after[2] = { memory, memory };
    int t;
    for (t = 0; t < 2; t++) {
      memcpy(order[t], first, sizeof first);
      model(&ops[op], &after[t], &order[t][t]);
      model(&ops[op], &after[t], &order[t][!t]);
      threads[t].regs = first[t];
      threads[t].has_read = threads[t].done = 0;
    }
    shared.memory = memory;
    __sync_synchronize();
    go = round;
    turn(round);
    while (!threads[1].done) sched_yield();
    __sync_synchronize();
    for (t = 0; t < 2; t++)
      if (shared.memory == after[t] && same(&threads[0].regs, &order[t][0]) && same(&threads[1].regs, &order[t][1])) break;
    if (t == 2 && !wrong++)
      fprintf(stderr, "%s, %s against %s, round %d: memory 0x%llx became 0x%llx, not 0x%llx or 0x%llx, or a register is"
              " wrong\n", ops[op].text, names[native0], names[native1], round,
              (unsigned long long)memory, (unsigned long long)shared.memory, (unsigned long long)after[0],
              (unsigned long long)after[1]);
  }
  pthread_join(thread, NULL);
  if (wrong) fprintf(stderr, "%s, %s against %s: wrong in %d of %d rounds\n", ops[op].text, names[native0],
                     names[native1], wrong, ROUNDS);
  return wrong;
}

int main(void) {
  int wrong = 0;
#ifdef __x86_64__
  const bool native = true;
#else
  const bool native = false;
#endif
  for (op = 0; op < ALL; op++) {
    bool plain = ops[op].kind == XADD_PLAIN; /* natively, not atomic */
    if (!plain && native) wrong += check(1, 1, 0) != 0;
    if (op < WHOLE) {
      wrong += check(0, 0, 0) != 0;
      if (!plain && native) wrong += check(0, 1, 0) != 0;
    }
    wrong += check(0, 0, 1) != 0;
  }
  if (wrong) return 1;
  printf("%d instructions, %d of them with atomic regions that do nothing, %d rounds of each on two threads%s", ALL, WHOLE,
         ROUNDS, native ? "" : ", lifted against lifted alone");
  return 0;
}
