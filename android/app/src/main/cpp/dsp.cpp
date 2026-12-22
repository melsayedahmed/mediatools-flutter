#include "dsp.h"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <numeric>

namespace mt {

static const double kPi = 3.14159265358979323846;

static inline int16_t clip16(float v) {
  v = v < -32768.f ? -32768.f : (v > 32767.f ? 32767.f : v);
  return (int16_t)lrintf(v);
}

// ── Resampler ───────────────────────────────────────────────────────────

void Resampler::init(int inRate, int outRate, int channels) {
  channels_ = channels;
  copy_ = inRate == outRate;
  if (copy_) return;
  const int64_t g = std::gcd((int64_t)inRate, (int64_t)outRate);
  up_ = outRate / g;
  down_ = inRate / g;
  // Going down needs a lower cutoff, and so a longer filter, or high sounds fold back.
  const double cutoff = std::min(1.0, (double)outRate / inRate) * 0.95;
  half_ = (int)std::ceil(16 / cutoff);
  phases_ = 512;
  const int len = half_ * 2;
  table_.assign((size_t)(phases_ + 1) * len, 0.f);
  for (int p = 0; p <= phases_; p++) {
    double sum = 0;
    float* row = &table_[(size_t)p * len];
    for (int i = 0; i < len; i++) {
      const double x = i - half_ + 1 - (double)p / phases_;
      const double s = x == 0 ? 1 : std::sin(kPi * x * cutoff) / (kPi * x * cutoff);
      const double u = x / half_;
      const double w = std::fabs(u) >= 1 ? 0 : 0.42 + 0.5 * std::cos(kPi * u) + 0.08 * std::cos(2 * kPi * u);
      row[i] = (float)(s * w);
      sum += row[i];
    }
    for (int i = 0; i < len; i++) row[i] = (float)(row[i] / sum);
  }
  hist_.assign((size_t)(half_ - 1) * channels_, 0.f);
  base_ = -(half_ - 1);
  pos_ = 0;
}

void Resampler::run(std::vector<float>& out) {
  const int len = half_ * 2;
  const int64_t have = base_ + (int64_t)(hist_.size() / channels_);
  while (true) {
    const int64_t whole = pos_ / up_;
    if (whole + half_ >= have) break;
    const double frac = (double)(pos_ % up_) / up_ * phases_;
    const int p = (int)frac;
    const float mix = (float)(frac - p);
    const float* r0 = &table_[(size_t)p * len];
    const float* r1 = r0 + len;
    const float* src = &hist_[(size_t)(whole - half_ + 1 - base_) * channels_];
    for (int c = 0; c < channels_; c++) {
      float v = 0;
      for (int i = 0; i < len; i++) v += src[i * channels_ + c] * (r0[i] + (r1[i] - r0[i]) * mix);
      out.push_back(v);
    }
    pos_ += down_;
  }
  const int64_t keepFrom = pos_ / up_ - half_ + 1;
  const int64_t drop = std::min<int64_t>(keepFrom - base_, (int64_t)(hist_.size() / channels_));
  if (drop > 0) {
    hist_.erase(hist_.begin(), hist_.begin() + drop * channels_);
    base_ += drop;
  }
}

void Resampler::process(const float* in, int frames, std::vector<float>& out) {
  if (copy_) {
    out.insert(out.end(), in, in + (size_t)frames * channels_);
    return;
  }
  hist_.insert(hist_.end(), in, in + (size_t)frames * channels_);
  run(out);
}

void Resampler::flush(std::vector<float>& out) {
  if (copy_) return;
  hist_.resize(hist_.size() + (size_t)half_ * channels_, 0.f);
  run(out);
}

// ── Denoiser ────────────────────────────────────────────────────────────

void Denoiser::init(int rate, int channels, float reductionDb) {
  channels_ = channels;
  n_ = 256;
  while (n_ < rate * 0.04) n_ <<= 1;  // about 40 ms
  hop_ = n_ / 4;
  floor_ = std::pow(10.f, -reductionDb / 20.f);
  window_.resize(n_);
  for (int i = 0; i < n_; i++) window_[i] = (float)std::sqrt(0.5 - 0.5 * std::cos(2 * kPi * i / n_));
  rev_.resize(n_);
  int bits = 0;
  while ((1 << bits) < n_) bits++;
  for (int i = 0; i < n_; i++) {
    int r = 0;
    for (int b = 0; b < bits; b++) r |= ((i >> b) & 1) << (bits - 1 - b);
    rev_[i] = r;
  }
  twiddle_.resize(n_);
  for (int i = 0; i < n_ / 2; i++) {
    twiddle_[2 * i] = (float)std::cos(2 * kPi * i / n_);
    twiddle_[2 * i + 1] = (float)-std::sin(2 * kPi * i / n_);
  }
  const int bins = n_ / 2 + 1;
  smooth_.assign(bins, 0.f);
  minNow_.assign(bins, 1e20f);
  for (auto& m : minPrev_) m.assign(bins, 1e20f);
  noise_.assign(bins, 0.f);
  gain_.assign(bins, 1.f);
  prevSnr_.assign(bins, 1.f);
  slotLen_ = std::max(4, (int)(0.35 * rate / hop_));
  in_.assign((size_t)(n_ - hop_) * channels_, 0.f);
  ola_.assign((size_t)n_ * channels_, 0.f);
  skip_ = n_ - hop_;
}

void Denoiser::fft(float* re, float* im, bool inverse) const {
  for (int i = 0; i < n_; i++)
    if (rev_[i] > i) {
      std::swap(re[i], re[rev_[i]]);
      std::swap(im[i], im[rev_[i]]);
    }
  for (int size = 2; size <= n_; size <<= 1) {
    const int half = size / 2, step = n_ / size;
    for (int i = 0; i < n_; i += size)
      for (int k = 0; k < half; k++) {
        const float wr = twiddle_[2 * k * step];
        const float wi = inverse ? -twiddle_[2 * k * step + 1] : twiddle_[2 * k * step + 1];
        const int a = i + k, b = a + half;
        const float tr = re[b] * wr - im[b] * wi, ti = re[b] * wi + im[b] * wr;
        re[b] = re[a] - tr;
        im[b] = im[a] - ti;
        re[a] += tr;
        im[a] += ti;
      }
  }
}

void Denoiser::frame(std::vector<float>& out) {
  const int bins = n_ / 2 + 1;
  std::vector<float> re((size_t)n_ * channels_), im((size_t)n_ * channels_), power(bins, 0.f);
  for (int c = 0; c < channels_; c++) {
    float *r = &re[(size_t)c * n_], *m = &im[(size_t)c * n_];
    for (int i = 0; i < n_; i++) r[i] = in_[(size_t)i * channels_ + c] * window_[i];
    fft(r, m, false);
    for (int k = 0; k < bins; k++) power[k] += (r[k] * r[k] + m[k] * m[k]) / channels_;
  }

  // Noise level per frequency: the quietest it has been over the last second and a half.
  for (int k = 0; k < bins; k++) {
    smooth_[k] = frame_ == 0 ? power[k] : 0.85f * smooth_[k] + 0.15f * power[k];
    minNow_[k] = std::min(minNow_[k], smooth_[k]);
    float low = minNow_[k];
    for (auto& m : minPrev_) low = std::min(low, m[k]);
    noise_[k] = low * 1.6f;  // a minimum reads below the average
  }
  if (++slot_ >= slotLen_) {
    slot_ = 0;
    for (int i = 3; i > 0; i--) minPrev_[i].swap(minPrev_[i - 1]);
    minPrev_[0].swap(minNow_);
    std::fill(minNow_.begin(), minNow_.end(), 1e20f);
  }
  frame_++;

  // Decision-directed Wiener gain: smooth over time, so no "musical" chirps.
  std::vector<float> g(bins);
  for (int k = 0; k < bins; k++) {
    const float post = power[k] / (noise_[k] + 1e-9f);
    const float prio = 0.96f * prevSnr_[k] + 0.04f * std::max(post - 1.f, 0.f);
    const float w = prio / (1.f + prio);
    prevSnr_[k] = w * w * post;
    g[k] = std::max(w, floor_);
  }
  for (int k = 0; k < bins; k++) gain_[k] = (g[std::max(0, k - 1)] + 2 * g[k] + g[std::min(bins - 1, k + 1)]) / 4;

  for (int c = 0; c < channels_; c++) {
    float *r = &re[(size_t)c * n_], *m = &im[(size_t)c * n_];
    for (int k = 0; k < bins; k++) {
      r[k] *= gain_[k];
      m[k] *= gain_[k];
      if (k > 0 && k < n_ / 2) {
        r[n_ - k] = r[k];
        m[n_ - k] = -m[k];
      }
    }
    fft(r, m, true);
    const float scale = 0.5f / n_;  // four overlapping sin² windows add up to two
    for (int i = 0; i < n_; i++) ola_[(size_t)i * channels_ + c] += r[i] * window_[i] * scale;
  }

  for (int i = 0; i < hop_; i++) {
    if (skip_ > 0) {
      skip_--;
      continue;
    }
    if (given_ >= taken_) break;
    out.insert(out.end(), &ola_[(size_t)i * channels_], &ola_[(size_t)i * channels_] + channels_);
    given_++;
  }
  std::memmove(ola_.data(), ola_.data() + (size_t)hop_ * channels_, (size_t)(n_ - hop_) * channels_ * sizeof(float));
  std::fill(ola_.begin() + (size_t)(n_ - hop_) * channels_, ola_.end(), 0.f);
  in_.erase(in_.begin(), in_.begin() + (size_t)hop_ * channels_);
}

void Denoiser::process(const float* in, int frames, std::vector<float>& out) {
  in_.insert(in_.end(), in, in + (size_t)frames * channels_);
  taken_ += frames;
  while (in_.size() >= (size_t)n_ * channels_) frame(out);
}

void Denoiser::flush(std::vector<float>& out) {
  while (given_ < taken_) {
    if (in_.size() < (size_t)n_ * channels_) in_.resize((size_t)n_ * channels_, 0.f);
    frame(out);
  }
}

// ── Filters ─────────────────────────────────────────────────────────────

static void highpassSection(double rate, double freq, double q, double* b, double* a) {
  const double w = 2 * kPi * freq / rate, al = std::sin(w) / (2 * q), c = std::cos(w), a0 = 1 + al;
  b[0] = (1 + c) / 2 / a0;
  b[1] = -(1 + c) / a0;
  b[2] = b[0];
  a[0] = 1;
  a[1] = -2 * c / a0;
  a[2] = (1 - al) / a0;
}

static inline double biquad(double x, const double* b, const double* a, double* z) {
  const double y = b[0] * x + z[0];
  z[0] = b[1] * x - a[1] * y + z[1];
  z[1] = b[2] * x - a[2] * y;
  return y;
}

// ── Chain ───────────────────────────────────────────────────────────────

Chain::Chain(const ChainConfig& c) : c_(c) {
  resampler_.init(c.inRate, c.outRate, c.outChannels);
  if (c.denoiseDb > 0) denoiser_.init(c.outRate, c.outChannels, c.denoiseDb);
  gain_ = std::pow(10.f, c.gainDb / 20.f);
  if (c.highpass) {
    highpassSection(c.outRate, 80, 0.54, b_[0], a_[0]);
    highpassSection(c.outRate, 80, 1.31, b_[1], a_[1]);
    hp_.assign((size_t)c.outChannels * 4, 0.0);
  }
  if (c.limiter) {
    look_ = std::max(1, c.outRate / 200);  // 5 ms ahead
    delay_.assign((size_t)look_ * c.outChannels, 0.f);
    minGain_.assign(look_, 1.f);
    release_ = 1.f - std::exp(-1.f / (0.08f * c.outRate));
    limSkip_ = look_;
  }
}

void Chain::process(const int16_t* in, int frames) {
  const int ic = c_.inChannels, oc = c_.outChannels;
  t1_.resize((size_t)frames * oc);
  for (int i = 0; i < frames; i++) {
    const int16_t* s = in + (size_t)i * ic;
    float* d = &t1_[(size_t)i * oc];
    if (ic == oc) {
      for (int c = 0; c < oc; c++) d[c] = s[c];
    } else if (oc == 1) {
      float sum = 0;
      for (int c = 0; c < ic; c++) sum += s[c];
      d[0] = sum / ic;
    } else if (ic == 1) {
      for (int c = 0; c < oc; c++) d[c] = s[0];
    } else {
      // Surround (L R C LFE Ls Rs …) to stereo: the centre holds the speech.
      const float k = 0.7071f;
      float l = s[0], r = s[1];
      if (ic >= 3) { l += k * s[2]; r += k * s[2]; }
      if (ic >= 6) { l += k * s[4]; r += k * s[5]; }
      d[0] = l / 2;
      d[1] = r / 2;
      for (int c = 2; c < oc; c++) d[c] = 0;
    }
  }
  t2_.clear();
  resampler_.process(t1_.data(), frames, t2_);
  tail(t2_);
}

void Chain::tail(std::vector<float>& x) {
  const int oc = c_.outChannels;
  if (c_.highpass)
    for (size_t i = 0; i < x.size(); i++) {
      double* z = &hp_[(i % oc) * 4];
      x[i] = (float)biquad(biquad(x[i], b_[0], a_[0], z), b_[1], a_[1], z + 2);
    }
  std::vector<float> clean;
  std::vector<float>* y = &x;
  if (c_.denoiseDb > 0) {
    clean.reserve(x.size());
    denoiser_.process(x.data(), (int)(x.size() / oc), clean);
    y = &clean;
  }
  if (gain_ != 1.f)
    for (float& v : *y) v *= gain_;
  if (c_.limiter) {
    limit(*y, false);
  } else {
    for (float v : *y) out_.push_back(clip16(v));
  }
}

void Chain::limit(std::vector<float>& x, bool end) {
  const int oc = c_.outChannels;
  if (end) x.resize(x.size() + (size_t)look_ * oc, 0.f);
  const float top = 32767.f * 0.97f;
  const size_t frames = x.size() / oc;
  for (size_t f = 0; f < frames; f++) {
    float peak = 0;
    for (int c = 0; c < oc; c++) peak = std::max(peak, std::fabs(x[f * oc + c]));
    minGain_[at_] = peak > top ? top / peak : 1.f;
    float want = 1.f;
    for (float g : minGain_) want = std::min(want, g);
    // Down in steps small enough to have arrived when the loud sample comes out; back up slowly.
    if (want < env_) env_ = std::max(want, env_ - (env_ - want) * 0.05f - 1.f / look_ * (1.f - want));
    else env_ += (want - env_) * release_;
    for (int c = 0; c < oc; c++) {
      float& slot = delay_[(size_t)at_ * oc + c];
      const float v = slot * env_;
      slot = x[f * oc + c];
      if (limSkip_ == 0) out_.push_back(clip16(std::max(-top, std::min(top, v))));
    }
    if (limSkip_ > 0) limSkip_--;
    at_ = (at_ + 1) % look_;
  }
}

void Chain::finish() {
  std::vector<float> rest;
  resampler_.flush(rest);
  tail(rest);
  if (c_.denoiseDb > 0) {
    std::vector<float> last;
    denoiser_.flush(last);
    if (gain_ != 1.f)
      for (float& v : last) v *= gain_;
    if (c_.limiter) limit(last, false);
    else
      for (float v : last) out_.push_back(clip16(v));
  }
  if (c_.limiter) {
    std::vector<float> none;
    limit(none, true);
  }
}

// ── Loudness ────────────────────────────────────────────────────────────

Loudness::Loudness(int rate, int channels) : channels_(channels), block_(std::max(1, rate / 10)) {
  // K-weighting: a high shelf for the head, then a high-pass.
  {
    const double f0 = 1681.974450955533, G = 3.999843853973347, Q = 0.7071752369554196;
    const double K = std::tan(kPi * f0 / rate), Vh = std::pow(10.0, G / 20), Vb = std::pow(Vh, 0.4996667741545416);
    const double a0 = 1 + K / Q + K * K;
    b_[0][0] = (Vh + Vb * K / Q + K * K) / a0;
    b_[0][1] = 2 * (K * K - Vh) / a0;
    b_[0][2] = (Vh - Vb * K / Q + K * K) / a0;
    a_[0][0] = 1;
    a_[0][1] = 2 * (K * K - 1) / a0;
    a_[0][2] = (1 - K / Q + K * K) / a0;
  }
  {
    const double f0 = 38.13547087602444, Q = 0.5003270373238773;
    const double K = std::tan(kPi * f0 / rate), a0 = 1 + K / Q + K * K;
    b_[1][0] = 1;
    b_[1][1] = -2;
    b_[1][2] = 1;
    a_[1][0] = 1;
    a_[1][1] = 2 * (K * K - 1) / a0;
    a_[1][2] = (1 - K / Q + K * K) / a0;
  }
  z_.assign((size_t)channels * 4, 0.0);
}

void Loudness::process(const int16_t* in, int frames) {
  for (int i = 0; i < frames; i++) {
    for (int c = 0; c < channels_; c++) {
      const int s = in[(size_t)i * channels_ + c];
      peak_ = std::max(peak_, s < 0 ? -s : s);
      double* z = &z_[(size_t)c * 4];
      const double y = biquad(biquad(s / 32768.0, b_[0], a_[0], z), b_[1], a_[1], z + 2);
      sum_ += y * y;
    }
    if (++n_ == block_) {
      steps_.push_back(sum_ / block_);
      sum_ = 0;
      n_ = 0;
    }
  }
}

double Loudness::integrated() const {
  std::vector<double> blocks;
  if (steps_.size() < 4) {
    // Shorter than one 400 ms block: use what there is.
    double all = sum_;
    for (double s : steps_) all += s * block_;
    const double frames = (double)steps_.size() * block_ + n_;
    if (frames > 0) blocks.push_back(all / frames);
  } else {
    for (size_t i = 0; i + 4 <= steps_.size(); i++) blocks.push_back((steps_[i] + steps_[i + 1] + steps_[i + 2] + steps_[i + 3]) / 4);
  }
  auto lufs = [](double e) { return e > 0 ? -0.691 + 10 * std::log10(e) : -200.0; };
  auto mean = [&](double gate) {
    double sum = 0;
    int n = 0;
    for (double e : blocks)
      if (lufs(e) > gate) {
        sum += e;
        n++;
      }
    return n ? sum / n : 0.0;
  };
  const double first = mean(-70);
  if (first <= 0) return -100;
  const double second = mean(lufs(first) - 10);
  return second > 0 ? lufs(second) : -100;
}

double Loudness::peakDb() const { return peak_ ? 20 * std::log10(peak_ / 32768.0) : -100; }

}  // namespace mt
