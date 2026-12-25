/* As roundsd.c, but each ROUNDSD's source is 64 bits of memory. Inline assembly fixes that form, which
   a compiler is free not to choose. noinline keeps round_sd_all_mem a standalone function whose bytes
   can be lifted on their own. */
#include <emmintrin.h>

#define ROUND(k) do { \
    __m128d v = va; \
    __asm__("roundsd $" #k ", %1, %0" : "+x"(v) : "m"(*b)); \
    _mm_storeu_pd(out + 2 * (k), v); \
  } while (0)

__attribute__((noinline)) void round_sd_all_mem(double out[8], const double a[2], const double b[2]) {
  __m128d va = _mm_loadu_pd(a);
  ROUND(0);
  ROUND(1);
  ROUND(2);
  ROUND(3);
}
