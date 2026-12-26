// Functions with dead computation. After mem2reg the unused locals become SSA values
// with no uses, so custom-dce can remove them. The live result must not change.
// The dead chains contain only pure arithmetic (no division by a variable), so
// removing them cannot change behaviour. No undefined behaviour (E33).
#include <stdint.h>
#include <stdio.h>

static uint32_t mix(uint32_t h, uint32_t v) { return (h ^ v) * 16777619u; }

// dead1 -> dead2 -> dead3 is a chain: removing dead3 makes dead2 dead, and so on.
static uint32_t work(uint32_t x) {
  uint32_t dead1 = x * 8u + 3u;
  uint32_t dead2 = dead1 / 4u;
  uint32_t dead3 = dead2 % 16u;
  (void)dead3;
  uint32_t live = x * 4u + 1u;
  return live;
}

// Partly dead: `unused` is dead, `used` feeds the result.
static uint32_t partly_dead(uint32_t a, uint32_t b) {
  uint32_t used = a * 16u;
  uint32_t unused = b * 32u + a;
  (void)unused;
  return used + b;
}

// Dead computation inside a loop body (not a cycle: it is recomputed each iteration).
static uint32_t dead_in_loop(uint32_t n) {
  uint32_t acc = 0;
  for (uint32_t i = 0; i < n; i++) {
    uint32_t waste = i * 64u + n / 8u;
    (void)waste;
    acc += i * 2u;
  }
  return acc;
}

int main(void) {
  uint32_t h = 2166136261u;
  for (uint32_t x = 0; x < 20u; x++) {
    uint32_t w = work(x * 13u);
    uint32_t p = partly_dead(x, x * 5u + 1u);
    uint32_t d = dead_in_loop(x * 3u);
    printf("x=%u work=%u partly=%u loop=%u\n", x, w, p, d);
    h = mix(mix(mix(h, w), p), d);
  }
  printf("checksum=%u\n", h);
  return (int)(h & 63u);
}
