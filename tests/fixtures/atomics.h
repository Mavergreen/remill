/* What tests/test-atomics.sh tests: every instruction an x86 processor makes atomic on memory, in each size.
   Each is OP(KIND, SIZE, TEXT): RDI is the address, RSI the register operand, and verify-atomics.c's `model` says what a
   KIND of SIZE bits does. XCHG with memory is atomic without LOCK. XADD without LOCK need not be, but remill makes it so:
   it is here as XADD_PLAIN. */
#define WIDE(kind, before, insn) \
  OP(kind, 16, before insn " word ptr [rdi], si") \
  OP(kind, 32, before insn " dword ptr [rdi], esi") \
  OP(kind, 64, before insn " qword ptr [rdi], rsi")
#define BINARY(kind, before, insn) \
  OP(kind, 8, before insn " byte ptr [rdi], sil") \
  WIDE(kind, before, insn)
#define UNARY(kind, insn) \
  OP(kind, 8, "lock " insn " byte ptr [rdi]") \
  OP(kind, 16, "lock " insn " word ptr [rdi]") \
  OP(kind, 32, "lock " insn " dword ptr [rdi]") \
  OP(kind, 64, "lock " insn " qword ptr [rdi]")

/* remill's semantics change the memory in one access. R10B gets whether a CMPXCHG stored. */
#define WHOLE_OPS \
  BINARY(XADD, "lock ", "xadd") \
  BINARY(XADD_PLAIN, "", "xadd") \
  OP(CMPXCHG, 8, "lock cmpxchg byte ptr [rdi], sil; sete r10b") \
  OP(CMPXCHG, 16, "lock cmpxchg word ptr [rdi], si; sete r10b") \
  OP(CMPXCHG, 32, "lock cmpxchg dword ptr [rdi], esi; sete r10b") \
  OP(CMPXCHG, 64, "lock cmpxchg qword ptr [rdi], rsi; sete r10b") \
  OP(CMPXCHG8B, 64, "lock cmpxchg8b qword ptr [rdi]; sete r10b") \
  OP(CMPXCHG16B, 128, "lock cmpxchg16b xmmword ptr [rdi]; sete r10b")

/* They read it, compute and write it, between __remill_atomic_begin and __remill_atomic_end, and are atomic only as far
   as whoever supplies those two keeps other threads out. ADC and SBB start with the carry set. */
#define REGION_OPS \
  BINARY(XCHG, "", "xchg") \
  BINARY(ADD, "lock ", "add") \
  BINARY(SUB, "lock ", "sub") \
  BINARY(ADC, "stc; lock ", "adc") \
  BINARY(SBB, "stc; lock ", "sbb") \
  BINARY(AND, "lock ", "and") \
  BINARY(OR, "lock ", "or") \
  BINARY(XOR, "lock ", "xor") \
  UNARY(INC, "inc") \
  UNARY(DEC, "dec") \
  UNARY(NEG, "neg") \
  UNARY(NOT, "not") \
  WIDE(BTS, "lock ", "bts") \
  WIDE(BTR, "lock ", "btr") \
  WIDE(BTC, "lock ", "btc")
