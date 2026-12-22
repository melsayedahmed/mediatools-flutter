#pragma once
#include <cstdint>
#include <vector>

namespace mt {

struct ChainConfig {
  int inRate, inChannels, outRate, outChannels;
  float gainDb = 0;        // applied before the limiter
  bool limiter = false;
  bool highpass = false;   // 80 Hz, for rumble and handling noise
  float denoiseDb = 0;     // most a frequency may be turned down; 0 = off
  float fadeSeconds = 0;
};

/** Sample-rate conversion with a windowed sinc. */
class Resampler {
 public:
  void init(int inRate, int outRate, int channels);
  void process(const float* in, int frames, std::vector<float>& out);
  void flush(std::vector<float>& out);

 private:
  int channels_ = 0, half_ = 0, phases_ = 0;
  int64_t up_ = 1, down_ = 1, pos_ = 0, base_ = 0;
  bool copy_ = true;
  std::vector<float> table_, hist_;
  void run(std::vector<float>& out);
};

/** Turns down steady background noise (hiss, fans, air conditioning) between and under speech. */
class Denoiser {
 public:
  void init(int rate, int channels, float reductionDb);
  void process(const float* in, int frames, std::vector<float>& out);
  void flush(std::vector<float>& out);

 private:
  int n_ = 0, hop_ = 0, channels_ = 0;
  float floor_ = 0;
  std::vector<float> window_, in_, ola_, twiddle_;
  std::vector<int> rev_;
  std::vector<float> smooth_, minNow_, minPrev_[4], noise_, gain_, prevSnr_;
  int frame_ = 0, slot_ = 0, slotLen_ = 0;
  int64_t taken_ = 0, given_ = 0;
  int64_t skip_ = 0;
  void fft(float* re, float* im, bool inverse) const;
  void frame(std::vector<float>& out);
};

/** Everything done to a sound between decoding and encoding. */
class Chain {
 public:
  explicit Chain(const ChainConfig& c);
  /** Interleaved 16-bit in, interleaved 16-bit out (kept until taken). */
  void process(const int16_t* in, int frames);
  void finish();
  std::vector<int16_t>& output() { return out_; }

 private:
  ChainConfig c_;
  Resampler resampler_;
  Denoiser denoiser_;
  float gain_ = 1;
  // high-pass, two sections per channel
  double b_[2][3], a_[2][3];
  std::vector<double> hp_;
  // limiter
  std::vector<float> delay_;
  int look_ = 0, at_ = 0;
  int64_t limSkip_ = 0;
  float env_ = 1, release_ = 0;
  std::vector<float> minGain_;
  std::vector<int16_t> out_;
  std::vector<float> t1_, t2_;
  void tail(std::vector<float>& x);
  void limit(std::vector<float>& x, bool end);
};

/** Loudness by ITU-R BS.1770 (what "-16 LUFS" means) and the highest sample. */
class Loudness {
 public:
  Loudness(int rate, int channels);
  void process(const int16_t* in, int frames);
  /** LUFS, or -100 for silence. */
  double integrated() const;
  double peakDb() const;

 private:
  int channels_, block_;
  double b_[2][3], a_[2][3];
  std::vector<double> z_;
  std::vector<double> steps_;  // energy of each 100 ms
  double sum_ = 0;
  int n_ = 0;
  int peak_ = 0;
};

}  // namespace mt
