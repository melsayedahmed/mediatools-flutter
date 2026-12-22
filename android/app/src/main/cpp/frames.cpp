#include "frames.h"

#include <algorithm>
#include <cstdlib>
#include <cstring>

namespace mt {

float keepChanges(uint8_t* cur, uint8_t* shown, int w, int h, int tolerance) {
  const size_t total = (size_t)w * h;
  for (size_t i = 0; i < total; i++)
    if (cur[i * 4 + 3] + 24 < shown[i * 4 + 3]) return -1;
  int kept = 0, blocks = 0;
  for (int by = 0; by < h; by += 8)
    for (int bx = 0; bx < w; bx += 8) {
      const int ex = std::min(w, bx + 8), ey = std::min(h, by + 8);
      bool same = true;
      int sum = 0;
      for (int y = by; y < ey && same; y++)
        for (int x = bx; x < ex; x++) {
          const uint8_t *a = cur + ((size_t)y * w + x) * 4, *b = shown + ((size_t)y * w + x) * 4;
          const int d = std::max(std::max(std::abs(a[0] - b[0]), std::abs(a[1] - b[1])), std::max(std::abs(a[2] - b[2]), std::abs(a[3] - b[3])));
          sum += d;
          if (d > tolerance * 2) {
            same = false;
            break;
          }
        }
      if (same && sum > tolerance * (ex - bx) * (ey - by) / 2) same = false;
      blocks++;
      if (!same) kept++;
      for (int y = by; y < ey; y++) {
        uint8_t *a = cur + ((size_t)y * w + bx) * 4, *b = shown + ((size_t)y * w + bx) * 4;
        if (same) std::memset(a, 0, (size_t)(ex - bx) * 4);
        else std::memcpy(b, a, (size_t)(ex - bx) * 4);
      }
    }
  return (float)kept / blocks;
}

}  // namespace mt
