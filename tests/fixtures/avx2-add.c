/* Compiled with -mavx2 -O2, clang vectorizes this loop into ymm adds. noinline keeps
   vec_add_i32 a standalone function whose bytes can be lifted on their own. */
#include <stddef.h>
#include <stdint.h>

__attribute__((noinline)) void vec_add_i32(int32_t *out, const int32_t *a, const int32_t *b, size_t n) {
  for (size_t i = 0; i < n; i++)
    out[i] = a[i] + b[i];
}
