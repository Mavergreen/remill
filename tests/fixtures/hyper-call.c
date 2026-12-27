/* Link-only runtime for the CPUID and RDTSC traces in test-gaps.sh. */
#include <stdint.h>

void *__remill_sync_hyper_call(void *state, void *memory, uint32_t call) {
  return memory;
}

uint64_t __remill_read_memory_64(void *memory, uint64_t address) {
  return 0;
}

void *__remill_function_return(void *state, uint64_t pc, void *memory) {
  return memory;
}

int main(void) { return 0; }
