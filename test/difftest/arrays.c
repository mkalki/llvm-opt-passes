// Arrays: fill, prefix sum, in-place reverse, histogram, bubble sort.
// Every element is written before it is read and every index is in range (E33).
#include <stdint.h>
#include <stdio.h>

static uint32_t mix(uint32_t h, uint32_t v) { return (h ^ v) * 16777619u; }

#define N 64u

int main(void) {
  uint32_t a[N];
  for (uint32_t i = 0; i < N; i++)
    a[i] = (i * 37u + 11u) % 64u;

  uint32_t h = 2166136261u;

  // Prefix sums (wrap-around is well defined for unsigned).
  uint32_t pre[N];
  uint32_t run = 0;
  for (uint32_t i = 0; i < N; i++) {
    run += a[i] * 8u;
    pre[i] = run;
  }
  printf("pre[0]=%u pre[31]=%u pre[63]=%u\n", pre[0], pre[31], pre[63]);
  h = mix(mix(mix(h, pre[0]), pre[31]), pre[63]);

  // Reverse in place: swap a[i] and a[N-1-i].
  for (uint32_t i = 0; i < N / 2u; i++) {
    uint32_t t = a[i];
    a[i] = a[N - 1u - i];
    a[N - 1u - i] = t;
  }
  printf("a[0]=%u a[1]=%u a[62]=%u a[63]=%u\n", a[0], a[1], a[62], a[63]);
  h = mix(mix(mix(mix(h, a[0]), a[1]), a[62]), a[63]);

  // Histogram into 16 buckets with a power-of-two remainder.
  uint32_t hist[16];
  for (uint32_t i = 0; i < 16u; i++)
    hist[i] = 0u;
  for (uint32_t i = 0; i < N; i++)
    hist[a[i] % 16u]++;
  for (uint32_t i = 0; i < 16u; i++) {
    printf("hist[%u]=%u\n", i, hist[i]);
    h = mix(h, hist[i]);
  }

  // Bubble sort of the first 16 elements.
  uint32_t s[16];
  for (uint32_t i = 0; i < 16u; i++)
    s[i] = a[i * 4u];
  for (uint32_t pass = 0; pass < 15u; pass++)
    for (uint32_t i = 0; i + 1u < 16u - pass; i++)
      if (s[i] > s[i + 1u]) {
        uint32_t t = s[i];
        s[i] = s[i + 1u];
        s[i + 1u] = t;
      }
  for (uint32_t i = 0; i < 16u; i++) {
    printf("s[%u]=%u\n", i, s[i]);
    h = mix(h, s[i]);
  }

  printf("checksum=%u\n", h);
  return (int)(h & 63u);
}
