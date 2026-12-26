/* gemm: C = beta*C + alpha*A*B, modelled on PolyBench gemm, in unsigned 32-bit integers.
 * Fixed size, unsigned arithmetic only (wraparound is defined, so no undefined behaviour, E33).
 * The last line printed is a checksum so the optimizer cannot delete the work (E34). */
#include <stdint.h>
#include <stdio.h>

#define N 200u

static uint32_t A[N][N], B[N][N], C[N][N];

static void init(void) {
  for (unsigned i = 0; i < N; i++)
    for (unsigned j = 0; j < N; j++) {
      A[i][j] = (i * j + 1) % 8;
      B[i][j] = (i + j) % 16;
      C[i][j] = (i * 3 + j) % 32;
    }
}

static void kernel_gemm(void) {
  const uint32_t alpha = 3, beta = 2;
  for (unsigned i = 0; i < N; i++) {
    for (unsigned j = 0; j < N; j++)
      C[i][j] *= beta;
    for (unsigned k = 0; k < N; k++)
      for (unsigned j = 0; j < N; j++)
        C[i][j] += alpha * A[i][k] * B[k][j];
  }
}

int main(void) {
  init();
  kernel_gemm();
  uint64_t sum = 0;
  for (unsigned i = 0; i < N; i++)
    for (unsigned j = 0; j < N; j++)
      sum = sum * 31 + C[i][j];
  printf("checksum: %llu\n", (unsigned long long)sum);
  return 0;
}
