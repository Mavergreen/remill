/* Compiled with -msse4.1 -O2, this is one PMINUW of two 128-bit operands. noinline keeps
   min_epu16 a standalone function whose bytes can be lifted on their own. */
#include <smmintrin.h>
#include <stdint.h>

__attribute__((noinline)) void min_epu16(uint16_t out[8], const uint16_t a[8], const uint16_t b[8]) {
  __m128i va = _mm_loadu_si128((const __m128i *)a);
  __m128i vb = _mm_loadu_si128((const __m128i *)b);
  _mm_storeu_si128((__m128i *)out, _mm_min_epu16(va, vb));
}
