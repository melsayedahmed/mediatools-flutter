#include "gif.h"

#include <algorithm>
#include <cstdlib>
#include <cstring>

namespace mt {

static const int kTransparent = 255;
static const int kColors = 255;

Gif::Gif(FILE* file, int width, int height, bool loop) : file_(file), w_(width), h_(height) {
  shown_.assign((size_t)w_ * h_ * 3, 0);
  index_.assign((size_t)w_ * h_, 0);
  lookup_.assign(32768, -1);
  put("GIF89a", 6);
  put16(w_);
  put16(h_);
  put8(0x70);  // no shared palette
  put8(0);
  put8(0);
  if (loop) {
    put("\x21\xFF\x0BNETSCAPE2.0\x03\x01", 16);
    put16(0);
    put8(0);
  }
}

Gif::~Gif() {
  if (file_) fclose(file_);
}

void Gif::put(const void* data, size_t n) {
  if (ok_ && fwrite(data, 1, n, file_) != n) ok_ = false;
}
void Gif::put8(int v) {
  const uint8_t b = (uint8_t)v;
  put(&b, 1);
}
void Gif::put16(int v) {
  put8(v & 255);
  put8(v >> 8 & 255);
}

/** Median cut over the colours of the pixels that will be drawn. */
void Gif::buildPalette(const uint8_t* rgba, const std::vector<uint8_t>& changed) {
  struct Bin {
    uint32_t n;
    uint64_t r, g, b;
  };
  std::vector<Bin> bins(32768, Bin{0, 0, 0, 0});
  const size_t total = (size_t)w_ * h_;
  for (size_t i = 0; i < total; i++) {
    if (!changed[i]) continue;
    const uint8_t* p = rgba + i * 4;
    Bin& b = bins[(p[0] >> 3) << 10 | (p[1] >> 3) << 5 | (p[2] >> 3)];
    b.n++;
    b.r += p[0];
    b.g += p[1];
    b.b += p[2];
  }
  std::vector<uint16_t> used;
  for (int i = 0; i < 32768; i++)
    if (bins[i].n) used.push_back((uint16_t)i);

  struct Box {
    int from, to;
    uint64_t n;
    int axis;
    double score;
  };
  auto channel = [](uint16_t c, int axis) { return axis == 0 ? c >> 10 : axis == 1 ? c >> 5 & 31 : c & 31; };
  auto measure = [&](Box& box) {
    double sum[3] = {0, 0, 0}, sq[3] = {0, 0, 0};
    box.n = 0;
    for (int i = box.from; i < box.to; i++) {
      const double n = bins[used[i]].n;
      box.n += bins[used[i]].n;
      for (int a = 0; a < 3; a++) {
        const double v = channel(used[i], a);
        sum[a] += v * n;
        sq[a] += v * v * n;
      }
    }
    static const double weight[3] = {1.0, 1.6, 0.7};  // eyes notice green most
    box.score = -1;
    box.axis = 1;
    for (int a = 0; a < 3; a++) {
      const double spread = (sq[a] - sum[a] * sum[a] / box.n) * weight[a];
      if (spread > box.score) {
        box.score = spread;
        box.axis = a;
      }
    }
    if (box.to - box.from < 2) box.score = -1;
  };
  std::vector<Box> boxes;
  if (!used.empty()) {
    boxes.push_back(Box{0, (int)used.size(), 0, 0, 0});
    measure(boxes[0]);
  }
  while (!boxes.empty() && (int)boxes.size() < kColors) {
    int best = -1;
    for (int i = 0; i < (int)boxes.size(); i++)
      if (boxes[i].score > 0 && (best < 0 || boxes[i].score > boxes[best].score)) best = i;
    if (best < 0) break;
    Box box = boxes[best];
    const int axis = box.axis;
    std::sort(used.begin() + box.from, used.begin() + box.to, [&](uint16_t a, uint16_t b) { return channel(a, axis) < channel(b, axis); });
    double mean = 0;
    for (int i = box.from; i < box.to; i++) mean += (double)channel(used[i], axis) * bins[used[i]].n;
    mean /= (double)box.n;
    int cut = box.from + 1;
    while (cut < box.to - 1 && channel(used[cut], axis) <= mean) cut++;
    Box a{box.from, cut, 0, 0, 0}, b{cut, box.to, 0, 0, 0};
    measure(a);
    measure(b);
    boxes[best] = a;
    boxes.push_back(b);
  }
  std::memset(palette_, 0, sizeof(palette_));
  for (size_t i = 0; i < boxes.size(); i++) {
    uint64_t r = 0, g = 0, b = 0, n = 0;
    for (int k = boxes[i].from; k < boxes[i].to; k++) {
      const Bin& c = bins[used[k]];
      r += c.r;
      g += c.g;
      b += c.b;
      n += c.n;
    }
    palette_[i][0] = (uint8_t)((r + n / 2) / n);
    palette_[i][1] = (uint8_t)((g + n / 2) / n);
    palette_[i][2] = (uint8_t)((b + n / 2) / n);
  }
  std::fill(lookup_.begin(), lookup_.end(), (int16_t)-1);
}

int Gif::nearest(int r, int g, int b) {
  const int key = (r >> 3) << 10 | (g >> 3) << 5 | (b >> 3);
  if (lookup_[key] >= 0) return lookup_[key];
  const int cr = (r & ~7) + 4, cg = (g & ~7) + 4, cb = (b & ~7) + 4;
  int best = 0, dist = 1 << 30;
  for (int i = 0; i < kColors; i++) {
    const int dr = cr - palette_[i][0], dg = cg - palette_[i][1], db = cb - palette_[i][2];
    const int d = 3 * dr * dr + 5 * dg * dg + 2 * db * db;
    if (d < dist) {
      dist = d;
      best = i;
    }
  }
  return lookup_[key] = (int16_t)best;
}

bool Gif::add(const uint8_t* rgba, int delay) {
  if (!ok_ || done_) return false;
  const size_t total = (size_t)w_ * h_;
  std::vector<uint8_t> changed(total, 1);
  int x0 = 0, y0 = 0, x1 = w_, y1 = h_;
  if (frames_ > 0) {
    x0 = w_;
    y0 = h_;
    x1 = y1 = 0;
    for (int y = 0; y < h_; y++)
      for (int x = 0; x < w_; x++) {
        const size_t i = (size_t)y * w_ + x;
        const uint8_t* p = rgba + i * 4;
        const uint8_t* q = &shown_[i * 3];
        const int d = std::max(std::abs(p[0] - q[0]), std::max(std::abs(p[1] - q[1]), std::abs(p[2] - q[2])));
        if (d <= 6) {
          changed[i] = 0;
          continue;
        }
        x0 = std::min(x0, x);
        x1 = std::max(x1, x + 1);
        y0 = std::min(y0, y);
        y1 = std::max(y1, y + 1);
      }
    if (x1 <= x0) {  // nothing moved: one invisible pixel keeps the timing
      x0 = y0 = 0;
      x1 = y1 = 1;
    }
  }
  buildPalette(rgba, changed);

  static const int8_t bayer[4][4] = {{-8, 0, -6, 2}, {4, -4, 6, -2}, {-5, 3, -7, 1}, {7, -1, 5, -3}};
  for (int y = y0; y < y1; y++)
    for (int x = x0; x < x1; x++) {
      const size_t i = (size_t)y * w_ + x;
      if (!changed[i]) {
        index_[i] = kTransparent;
        continue;
      }
      const uint8_t* p = rgba + i * 4;
      const int d = bayer[y & 3][x & 3] / 2;
      auto c = [d](int v) { return std::max(0, std::min(255, v + d)); };
      index_[i] = (uint8_t)nearest(c(p[0]), c(p[1]), c(p[2]));
      std::memcpy(&shown_[i * 3], p, 3);
    }

  delay = std::max(2, delay);
  put("\x21\xF9\x04", 3);
  put8(1 << 2 | 1);  // keep what is there, one colour is see-through
  put16(delay);
  put8(kTransparent);
  put8(0);
  put8(0x2C);
  put16(x0);
  put16(y0);
  put16(x1 - x0);
  put16(y1 - y0);
  put8(0x87);  // own palette, 256 colours
  put(palette_, sizeof(palette_));
  lzw(&index_[(size_t)y0 * w_ + x0], w_, x1 - x0, y1 - y0);
  frames_++;
  return ok_;
}

void Gif::lzw(const uint8_t* px, int stride, int w, int h) {
  put8(8);
  uint8_t block[256];
  int blockLen = 0;
  uint32_t bits = 0;
  int bitCount = 0;
  auto byte = [&](uint8_t b) {
    block[1 + blockLen++] = b;
    if (blockLen == 255) {
      block[0] = 255;
      put(block, 256);
      blockLen = 0;
    }
  };
  int size = 9;
  auto code = [&](int c) {
    bits |= (uint32_t)c << bitCount;
    bitCount += size;
    while (bitCount >= 8) {
      byte((uint8_t)bits);
      bits >>= 8;
      bitCount -= 8;
    }
  };
  static const int kHash = 8192;
  std::vector<int32_t> keys(kHash, -1);
  std::vector<int16_t> vals(kHash);
  int next = 258;
  code(256);
  int cur = px[0];
  for (int y = 0; y < h; y++)
    for (int x = y == 0 ? 1 : 0; x < w; x++) {
      const int c = px[(size_t)y * stride + x];
      const int32_t key = cur << 8 | c;
      int slot = (key * 2654435761u) >> 19 & (kHash - 1);
      while (keys[slot] >= 0 && keys[slot] != key) slot = (slot + 1) & (kHash - 1);
      if (keys[slot] == key) {
        cur = vals[slot];
        continue;
      }
      code(cur);
      if (next < 4096) {
        if (next == 1 << size && size < 12) size++;
        keys[slot] = key;
        vals[slot] = (int16_t)next++;
      } else {
        code(256);
        std::fill(keys.begin(), keys.end(), -1);
        next = 258;
        size = 9;
      }
      cur = c;
    }
  code(cur);
  if (next == 1 << size && size < 12) size++;
  code(257);
  if (bitCount > 0) byte((uint8_t)bits);
  if (blockLen) {
    block[0] = (uint8_t)blockLen;
    put(block, (size_t)blockLen + 1);
  }
  put8(0);
}

bool Gif::finish() {
  if (done_) return ok_;
  done_ = true;
  put8(0x3B);
  if (fflush(file_) != 0) ok_ = false;
  fclose(file_);
  file_ = nullptr;
  return ok_;
}

}  // namespace mt
