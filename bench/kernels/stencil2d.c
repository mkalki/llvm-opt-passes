/* stencil2d: 5-point Jacobi-style stencil, modelled on PolyBench jacobi-2d, in unsigned 32-bit integers.
 * The average divides by 4 (PolyBench multiplies a double by 0.2).
 * Fixed size, unsigned arithmetic only (no undefined behaviour, E33).
 * The last line printed is a checksum so the optimizer cannot delete the work (E34). */
#include <stdint.h>
#include <stdio.h>

#define N 400u
#define STEPS 20u

static uint32_t A[N][N], B[N][N];

static void init(void) {
  for (unsigned i = 0; i < N; i++)
    for (unsigned j = 0; j < N; j++) {
      A[i][j] = (i * (j + 2) + 2) % 64;
      B[i][j] = (i * (j + 3) + 3) % 64;
    }
}

static void kernel_stencil(void) {
  for (unsigned t = 0; t < STEPS; t++) {
    for (unsigned i = 1; i < N - 1; i++)
      for (unsigned j = 1; j < N - 1; j++)
        B[i][j] = (A[i][j] + A[i][j - 1] + A[i][j + 1] + A[i + 1][j] + A[i - 1][j]) / 4;
    for (unsigned i = 1; i < N - 1; i++)
      for (unsigned j = 1; j < N - 1; j++)
        A[i][j] = (B[i][j] + B[i][j - 1] + B[i][j + 1] + B[i + 1][j] + B[i - 1][j]) / 4;
  }
}

int main(void) {
  init();
  kernel_stencil();
  uint64_t sum = 0;
  for (unsigned i = 0; i < N; i++)
    for (unsigned j = 0; j < N; j++)
      sum = sum * 31 + A[i][j];
  printf("checksum: %llu\n", (unsigned long long)sum);
  return 0;
}
