// 64-bit and 16-bit values. Operations on uint64_t become i64 mul/udiv/urem in the IR.
// uint16_t operands are widened to uint32_t on purpose: promoting to int could overflow
// (undefined behaviour). Everything is unsigned, so wrap-around is defined (E33).
#include <inttypes.h>
#include <stdint.h>
#include <stdio.h>

static uint32_t mix(uint32_t h, uint32_t v) { return (h ^ v) * 16777619u; }

static uint64_t f64(uint64_t x) {
  return x * 0x100000000ull + x / (1ull << 40) + x % (1ull << 20) + x * 2ull;
}

static uint16_t f16(uint16_t x) {
  uint32_t w = x; // unsigned 32-bit arithmetic, then truncated to 16 bits
  return (uint16_t)(w * 64u + w / 2u + w % 32u);
}

int main(void) {
  static const uint64_t in64[] = {0ull, 1ull, 2ull, 1000ull, 0xffffffffull,
                                  0x100000000ull, 0x123456789abcdefull,
                                  0x8000000000000000ull, 0xffffffffffffffffull};
  uint32_t h = 2166136261u;
  for (unsigned i = 0; i < sizeof(in64) / sizeof(in64[0]); i++) {
    uint64_t r = f64(in64[i]);
    printf("f64(%" PRIu64 ")=%" PRIu64 "\n", in64[i], r);
    h = mix(mix(h, (uint32_t)r), (uint32_t)(r >> 32));
  }
  for (uint32_t v = 0; v <= 65535u; v += 4369u) {
    uint16_t r = f16((uint16_t)v);
    printf("f16(%u)=%u\n", v, (unsigned)r);
    h = mix(h, r);
  }
  printf("checksum=%u\n", h);
  return (int)(h & 63u);
}
