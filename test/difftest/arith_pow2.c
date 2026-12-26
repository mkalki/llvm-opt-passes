// Multiplication, division and remainder by powers of two on 32-bit values.
// Unsigned ops are the ones custom-strength-red rewrites. The signed ops use
// small or constant-divisor inputs and must stay correct (sdiv/srem are not rewritten).
// No undefined behaviour: unsigned arithmetic wraps, signed values stay small (E33).
#include <stdint.h>
#include <stdio.h>

static uint32_t mix(uint32_t h, uint32_t v) { return (h ^ v) * 16777619u; }

static uint32_t mul_pow2(uint32_t x) {
  return x * 2u + x * 8u + x * 1024u + x * 0x80000000u;
}
static uint32_t div_pow2(uint32_t x) {
  return x / 2u + x / 16u + x / 65536u + x / 0x80000000u;
}
static uint32_t rem_pow2(uint32_t x) {
  return x % 2u + x % 8u + x % 256u + x % 0x80000000u;
}
// |x| <= 1000, so x * 20 cannot overflow.
static int32_t smul(int32_t x) { return x * 4 + x * 16; }
// Negative x: rounds toward zero. Not rewritten by our pass.
static int32_t sdiv8(int32_t x) { return x / 8 + x % 8; }

int main(void) {
  static const uint32_t in[] = {0u,     1u,         2u,          3u,         7u,
                                8u,     255u,       256u,        65535u,     65536u,
                                123456789u, 0x7fffffffu, 0x80000000u, 0xffffffffu};
  uint32_t h = 2166136261u;
  for (unsigned i = 0; i < sizeof(in) / sizeof(in[0]); i++) {
    uint32_t m = mul_pow2(in[i]);
    uint32_t d = div_pow2(in[i]);
    uint32_t r = rem_pow2(in[i]);
    printf("x=%u mul=%u div=%u rem=%u\n", in[i], m, d, r);
    h = mix(mix(mix(h, m), d), r);
  }
  for (int32_t s = -1000; s <= 1000; s += 37) {
    int32_t a = smul(s);
    int32_t b = sdiv8(s);
    printf("s=%d smul=%d sdiv8=%d\n", s, a, b);
    h = mix(mix(h, (uint32_t)a), (uint32_t)b);
  }
  printf("checksum=%u\n", h);
  return (int)(h & 63u);
}
