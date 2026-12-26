// Nested loops (two and three deep) with index arithmetic written as multiplications
// by powers of two. Fixed trip counts, all memory initialised, unsigned wrap only (E33).
#include <stdint.h>
#include <stdio.h>

static uint32_t mix(uint32_t h, uint32_t v) { return (h ^ v) * 16777619u; }

#define N 8u

int main(void) {
  uint32_t m[N * N];
  for (uint32_t i = 0; i < N * N; i++)
    m[i] = 0u;

  // 8x8 table: m[i*8 + j] = (i*8 + j) * 4 + i % 4
  for (uint32_t i = 0; i < N; i++)
    for (uint32_t j = 0; j < N; j++)
      m[i * 8u + j] = (i * 8u + j) * 4u + i % 4u;

  uint32_t h = 2166136261u;
  for (uint32_t i = 0; i < N; i++) {
    uint32_t row = 0;
    for (uint32_t j = 0; j < N; j++)
      row += m[i * 8u + j] / 2u;
    printf("row %u sum/2 = %u\n", i, row);
    h = mix(h, row);
  }

  // Three levels: the inner expression mixes the outer indices.
  uint32_t total = 0;
  for (uint32_t i = 0; i < 4u; i++)
    for (uint32_t j = 0; j < 4u; j++)
      for (uint32_t k = 0; k < 4u; k++)
        total += ((i * 4u + j) * 2u + k) % 16u + i * 32u;
  printf("total=%u\n", total);
  h = mix(h, total);

  printf("checksum=%u\n", h);
  return (int)(h & 63u);
}
