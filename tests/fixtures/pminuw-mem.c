/* One PMINUW whose second operand is memory. Inline assembly fixes that form, which a compiler is
   free not to choose. The operand must be 16-byte aligned: the native instruction faults otherwise.
   noinline keeps min_epu16_mem a standalone function whose bytes can be lifted on their own. */
#include <emmintrin.h>
#include <stdint.h>

__attribute__((noinline)) void min_epu16_mem(uint16_t out[8], const uint16_t a[8], const uint16_t b[8]) {
  __m128i v = _mm_loadu_si128((const __m128i *)a);
  __asm__("pminuw %1, %0" : "+x"(v) : "m"(*(const __m128i *)b));
  _mm_storeu_si128((__m128i *)out, v);
}
