#pragma once
#include <cstdint>
#include <cstdio>
#include <vector>

namespace mt {

/** GIF89a writer: a palette per frame, and only the pixels that changed. */
class Gif {
 public:
  /** Takes over [file]. */
  Gif(FILE* file, int width, int height, bool loop);
  ~Gif();
  /** RGBA, [delay] in hundredths of a second. False when writing failed. */
  bool add(const uint8_t* rgba, int delay);
  bool finish();

 private:
  FILE* file_;
  int w_, h_, frames_ = 0;
  bool ok_ = true, done_ = false;
  std::vector<uint8_t> shown_;   // RGB as last sent, before quantizing
  std::vector<uint8_t> index_;
  std::vector<int16_t> lookup_;  // 15-bit colour → palette index
  uint8_t palette_[256][3];
  void buildPalette(const uint8_t* rgba, const std::vector<uint8_t>& changed);
  int nearest(int r, int g, int b);
  void lzw(const uint8_t* px, int stride, int w, int h);
  void put(const void* data, size_t n);
  void put8(int v);
  void put16(int v);
};

}  // namespace mt
