/* atax: y = A^T * (A * x), modelled on PolyBench atax, in unsigned 32-bit integers.
 * Fixed size, unsigned arithmetic only (no undefined behaviour, E33).
 * The last line printed is a checksum so the optimizer cannot delete the work (E34). */
#include <stdint.h>
#include <stdio.h>

#define M 1500u
#define N 1500u

static uint32_t A[M][N], x[N], y[N], tmp[M];

static void init(void) {
  for (unsigned i = 0; i < N; i++)
    x[i] = 1 + i / 4;
  for (unsigned i = 0; i < M; i++)
    for (unsigned j = 0; j < N; j++)
      A[i][j] = (i + j) % 16;
}

static void kernel_atax(void) {
  for (unsigned j = 0; j < N; j++)
    y[j] = 0;
  for (unsigned i = 0; i < M; i++) {
    tmp[i] = 0;
    for (unsigned j = 0; j < N; j++)
      tmp[i] += A[i][j] * x[j];
    for (unsigned j = 0; j < N; j++)
      y[j] += A[i][j] * tmp[i];
  }
}

int main(void) {
  init();
  kernel_atax();
  uint64_t sum = 0;
  for (unsigned j = 0; j < N; j++)
    sum = sum * 31 + y[j];
  printf("checksum: %llu\n", (unsigned long long)sum);
  return 0;
}
