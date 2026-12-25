/* Compiled with -msse4.1 -O2, each store is of one ROUNDSD, one per rounding-mode immediate:
   0 nearest even, 1 down, 2 up, 3 toward zero. Each keeps all 128 bits: the low lane is b[0]
   rounded, and the high lane must be a[1], untouched. noinline keeps round_sd_all a standalone
   function whose bytes can be lifted on their own. */
#include <smmintrin.h>

__attribute__((noinline)) void round_sd_all(double out[8], const double a[2], const double b[2]) {
  __m128d va = _mm_loadu_pd(a);
  __m128d vb = _mm_loadu_pd(b);
  _mm_storeu_pd(out + 0, _mm_round_sd(va, vb, 0));
  _mm_storeu_pd(out + 2, _mm_round_sd(va, vb, 1));
  _mm_storeu_pd(out + 4, _mm_round_sd(va, vb, 2));
  _mm_storeu_pd(out + 6, _mm_round_sd(va, vb, 3));
}
