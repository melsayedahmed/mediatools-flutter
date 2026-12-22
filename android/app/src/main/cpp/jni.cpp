#include <jni.h>
#include <unistd.h>

#include <algorithm>
#include <cstdio>
#include <cstring>
#include <vector>

#include "dsp.h"
#include "frames.h"
#include "gif.h"
#include "lame.h"

// Kotlin side: Native.kt. Buffers are always direct; sizes are checked there.
#define FN(ret, name) extern "C" JNIEXPORT ret JNICALL Java_app_mediatools_mobile_Native_##name

template <class T>
static T* at(JNIEnv* env, jobject buffer) {
  return static_cast<T*>(env->GetDirectBufferAddress(buffer));
}

// ── MP3 ─────────────────────────────────────────────────────────────────

FN(jlong, mp3Open)(JNIEnv*, jobject, jint rate, jint channels, jint kbps) {
  lame_t l = lame_init();
  if (!l) return 0;
  lame_set_in_samplerate(l, rate);
  lame_set_out_samplerate(l, rate);
  lame_set_num_channels(l, channels);
  lame_set_mode(l, channels == 1 ? MONO : JOINT_STEREO);
  lame_set_VBR(l, vbr_off);
  lame_set_brate(l, kbps);
  lame_set_quality(l, 5);
  lame_set_bWriteVbrTag(l, 1);
  lame_set_write_id3tag_automatic(l, 0);
  if (lame_init_params(l) < 0) {
    lame_close(l);
    return 0;
  }
  return reinterpret_cast<jlong>(l);
}

FN(jint, mp3Encode)(JNIEnv* env, jobject, jlong h, jobject pcm, jint frames, jobject out, jint capacity) {
  lame_t l = reinterpret_cast<lame_t>(h);
  short* in = at<short>(env, pcm);
  unsigned char* o = at<unsigned char>(env, out);
  return lame_get_num_channels(l) == 1 ? lame_encode_buffer(l, in, in, frames, o, capacity) : lame_encode_buffer_interleaved(l, in, frames, o, capacity);
}

FN(jint, mp3Flush)(JNIEnv* env, jobject, jlong h, jobject out, jint capacity) {
  return lame_encode_flush(reinterpret_cast<lame_t>(h), at<unsigned char>(env, out), capacity);
}

/** The first frame, rewritten at the end with the exact length for players. */
FN(jint, mp3Tag)(JNIEnv* env, jobject, jlong h, jobject out, jint capacity) {
  const size_t n = lame_get_lametag_frame(reinterpret_cast<lame_t>(h), at<unsigned char>(env, out), capacity);
  return n > (size_t)capacity ? 0 : (jint)n;
}

FN(void, mp3Close)(JNIEnv*, jobject, jlong h) { lame_close(reinterpret_cast<lame_t>(h)); }

// ── Sound ───────────────────────────────────────────────────────────────

FN(jlong, chainOpen)(JNIEnv*, jobject, jint inRate, jint inCh, jint outRate, jint outCh, jfloat gainDb, jboolean limiter, jboolean highpass, jfloat denoiseDb) {
  mt::ChainConfig c{inRate, inCh, outRate, outCh};
  c.gainDb = gainDb;
  c.limiter = limiter;
  c.highpass = highpass;
  c.denoiseDb = denoiseDb;
  return reinterpret_cast<jlong>(new mt::Chain(c));
}

FN(void, chainWrite)(JNIEnv* env, jobject, jlong h, jobject pcm, jint offset, jint frames) {
  reinterpret_cast<mt::Chain*>(h)->process(reinterpret_cast<const int16_t*>(at<uint8_t>(env, pcm) + offset), frames);
}

FN(void, chainFinish)(JNIEnv*, jobject, jlong h) { reinterpret_cast<mt::Chain*>(h)->finish(); }

/** Move up to [capacity] bytes of finished sound into [out]. */
FN(jint, chainRead)(JNIEnv* env, jobject, jlong h, jobject out, jint capacity) {
  auto& v = reinterpret_cast<mt::Chain*>(h)->output();
  const size_t n = std::min(v.size(), (size_t)capacity / 2);
  if (n) {
    std::memcpy(at<uint8_t>(env, out), v.data(), n * 2);
    v.erase(v.begin(), v.begin() + n);
  }
  return (jint)(n * 2);
}

FN(void, chainClose)(JNIEnv*, jobject, jlong h) { delete reinterpret_cast<mt::Chain*>(h); }

FN(jlong, loudOpen)(JNIEnv*, jobject, jint rate, jint channels) { return reinterpret_cast<jlong>(new mt::Loudness(rate, channels)); }

FN(void, loudWrite)(JNIEnv* env, jobject, jlong h, jobject pcm, jint offset, jint frames) {
  reinterpret_cast<mt::Loudness*>(h)->process(reinterpret_cast<const int16_t*>(at<uint8_t>(env, pcm) + offset), frames);
}

/** [integrated loudness in LUFS, peak in dBFS], and closes. */
FN(jdoubleArray, loudClose)(JNIEnv* env, jobject, jlong h) {
  auto* l = reinterpret_cast<mt::Loudness*>(h);
  const jdouble v[2] = {l->integrated(), l->peakDb()};
  delete l;
  jdoubleArray a = env->NewDoubleArray(2);
  env->SetDoubleArrayRegion(a, 0, 2, v);
  return a;
}

// ── Pictures ────────────────────────────────────────────────────────────

FN(jlong, gifOpen)(JNIEnv*, jobject, jint fd, jint w, jint h, jboolean loop) {
  const int own = dup(fd);
  FILE* f = own < 0 ? nullptr : fdopen(own, "wb");
  if (!f) return 0;
  return reinterpret_cast<jlong>(new mt::Gif(f, w, h, loop));
}

FN(jboolean, gifAdd)(JNIEnv* env, jobject, jlong h, jobject rgba, jint delay) {
  return reinterpret_cast<mt::Gif*>(h)->add(at<uint8_t>(env, rgba), delay);
}

FN(jboolean, gifClose)(JNIEnv*, jobject, jlong h) {
  auto* g = reinterpret_cast<mt::Gif*>(h);
  const bool ok = g->finish();
  delete g;
  return ok;
}

FN(jfloat, keepChanges)(JNIEnv* env, jobject, jobject cur, jobject shown, jint w, jint h, jint tolerance) {
  return mt::keepChanges(at<uint8_t>(env, cur), at<uint8_t>(env, shown), w, h, tolerance);
}
