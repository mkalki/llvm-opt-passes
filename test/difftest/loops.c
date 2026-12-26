// Single loops: for, while and do-while, with power-of-two mul/div/rem inside the body
// and a loop-invariant expression (k * 8u) that LICM will move later.
// Every loop has a fixed or provably finite trip count; no undefined behaviour (E33).
#include <stdint.h>
#include <stdio.h>

static uint32_t mix(uint32_t h, uint32_t v) { return (h ^ v) * 16777619u; }

static uint32_t for_loop(uint32_t k) {
  uint32_t sum = 0;
  for (uint32_t i = 0; i < 100u; i++) {
    sum += i * 16u;      // mul by 2^4
    sum += i / 4u;       // udiv by 2^2
    sum ^= i % 8u;       // urem by 2^3
    sum += k * 8u;       // invariant in the loop
  }
  return sum;
}

// Collatz steps for n; terminates for every start value used below (27 takes 111 steps).
static uint32_t collatz_steps(uint32_t n) {
  uint32_t steps = 0;
  while (n != 1u) {
    if (n % 2u == 0u)
      n = n / 2u;
    else
      n = 3u * n + 1u;
    steps++;
  }
  return steps;
}

static uint32_t countdown(uint32_t start) {
  uint32_t acc = 0;
  uint32_t v = start;
  do {
    acc += v * 4u;
    v = v / 2u;
  } while (v != 0u);
  return acc;
}

int main(void) {
  uint32_t h = 2166136261u;
  for (uint32_t k = 0; k < 5u; k++) {
    uint32_t r = for_loop(k);
    printf("for_loop(%u)=%u\n", k, r);
    h = mix(h, r);
  }
  static const uint32_t starts[] = {1u, 2u, 3u, 6u, 7u, 9u, 27u};
  for (unsigned i = 0; i < sizeof(starts) / sizeof(starts[0]); i++) {
    uint32_t s = collatz_steps(starts[i]);
    printf("collatz(%u)=%u\n", starts[i], s);
    h = mix(h, s);
  }
  for (uint32_t v = 1u; v < 5000u; v *= 7u) {
    uint32_t c = countdown(v);
    printf("countdown(%u)=%u\n", v, c);
    h = mix(h, c);
  }
  printf("checksum=%u\n", h);
  return (int)(h & 63u);
}
