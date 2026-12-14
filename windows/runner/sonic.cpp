#include "sonic.h"

#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <cstring>

namespace {

constexpr int16_t ClampSample(int32_t v) {
  if (v > 32767) return 32767;
  if (v < -32768) return -32768;
  return static_cast<int16_t>(v);
}

}  // namespace

SonicStream::SonicStream(int sample_rate, int channels)
    : sample_rate_(sample_rate > 8000 ? sample_rate : 8000),
      channels_(channels > 0 ? channels : 1),
      min_period_(std::max(4, sample_rate_ / 600)),
      max_period_(std::max(min_period_ + 2, sample_rate_ / 65)) {}

void SonicStream::SetSpeed(float speed) {
  if (speed < 0.25f) speed = 0.25f;
  if (speed > 4.0f) speed = 4.0f;
  speed_ = speed;
  balance_ = 0.0;
}

void SonicStream::Reset() {
  in_buf_.clear();
  out_buf_.clear();
  out_read_pos_ = 0;
  balance_ = 0.0;
}

int SonicStream::Available() const {
  if (out_read_pos_ >= out_buf_.size()) return 0;
  const size_t samples = out_buf_.size() - out_read_pos_;
  return static_cast<int>(samples / static_cast<size_t>(channels_));
}

void SonicStream::WriteShort(const int16_t* samples, int num_frames) {
  if (samples == nullptr || num_frames <= 0) return;
  const size_t count =
      static_cast<size_t>(num_frames) * static_cast<size_t>(channels_);
  in_buf_.insert(in_buf_.end(), samples, samples + count);
  ProcessBuffer(false);
}

int SonicStream::ReadShort(int16_t* out, int max_frames) {
  if (out == nullptr || max_frames <= 0) return 0;
  const int avail = Available();
  const int take = std::min(avail, max_frames);
  if (take <= 0) return 0;
  const size_t sample_count =
      static_cast<size_t>(take) * static_cast<size_t>(channels_);
  std::memcpy(out, out_buf_.data() + out_read_pos_,
              sample_count * sizeof(int16_t));
  out_read_pos_ += sample_count;
  if (out_read_pos_ >= out_buf_.size()) {
    out_buf_.clear();
    out_read_pos_ = 0;
  } else if (out_read_pos_ > 16384u) {
    out_buf_.erase(
        out_buf_.begin(),
        out_buf_.begin() + static_cast<ptrdiff_t>(out_read_pos_));
    out_read_pos_ = 0;
  }
  return take;
}

void SonicStream::Flush() {
  ProcessBuffer(true);
  if (!in_buf_.empty()) {
    out_buf_.insert(out_buf_.end(), in_buf_.begin(), in_buf_.end());
    in_buf_.clear();
  }
  balance_ = 0.0;
}

int SonicStream::FindPitchPeriod(const int16_t* mono,
                                 int available_frames) const {
  const int limit = std::min(max_period_, available_frames / 2);
  if (limit <= min_period_) return std::max(4, min_period_);

  int64_t energy = 0;
  for (int i = 0; i < limit; ++i) {
    energy += std::abs(static_cast<int>(mono[i]));
  }
  if (energy < static_cast<int64_t>(limit) * 8) {
    return (min_period_ + limit) / 2;
  }

  int best_period = min_period_;
  double min_diff = 1e18;
  // Ищем наименьшую среднюю разность (AMDF) с приоритетом основного тона (первой гармоники).
  for (int p = min_period_; p <= limit; ++p) {
    uint64_t diff_sum = 0;
    for (int i = 0; i < p; ++i) {
      diff_sum += static_cast<uint64_t>(
          std::abs(static_cast<int>(mono[i]) - static_cast<int>(mono[i + p])));
    }
    const double diff = static_cast<double>(diff_sum) / static_cast<double>(p);
    if (diff < min_diff * 0.96) {
      min_diff = diff;
      best_period = p;
    }
  }
  return best_period;
}

void SonicStream::CopyFrames(int count) {
  const int avail_frames =
      static_cast<int>(in_buf_.size() / static_cast<size_t>(channels_));
  const int n = std::min(count, avail_frames);
  if (n <= 0) return;
  const size_t samples =
      static_cast<size_t>(n) * static_cast<size_t>(channels_);
  out_buf_.insert(out_buf_.end(), in_buf_.begin(),
                  in_buf_.begin() + static_cast<ptrdiff_t>(samples));
  in_buf_.erase(in_buf_.begin(),
                in_buf_.begin() + static_cast<ptrdiff_t>(samples));
}

void SonicStream::SkipPitchPeriod(int period, int skip_periods) {
  const size_t p = static_cast<size_t>(period);
  const size_t second_offset =
      p * static_cast<size_t>(skip_periods) * static_cast<size_t>(channels_);
  const size_t ch = static_cast<size_t>(channels_);
  const size_t old_size = out_buf_.size();
  out_buf_.resize(old_size + p * ch);

  for (size_t i = 0; i < p; ++i) {
    const double w_up = static_cast<double>(i) / static_cast<double>(p);
    const double w_down = 1.0 - w_up;
    for (size_t c = 0; c < ch; ++c) {
      const double a = static_cast<double>(in_buf_[i * ch + c]);
      const double b = static_cast<double>(in_buf_[second_offset + i * ch + c]);
      out_buf_[old_size + i * ch + c] =
          ClampSample(static_cast<int32_t>(std::lround(a * w_down + b * w_up)));
    }
  }

  const size_t consumed =
      p * static_cast<size_t>(skip_periods + 1) * ch;
  in_buf_.erase(in_buf_.begin(),
                in_buf_.begin() + static_cast<ptrdiff_t>(consumed));
}

void SonicStream::InsertPitchPeriod(int period) {
  const size_t p = static_cast<size_t>(period);
  const size_t ch = static_cast<size_t>(channels_);
  const size_t old_size = out_buf_.size();
  out_buf_.resize(old_size + 2u * p * ch);

  std::memcpy(out_buf_.data() + old_size, in_buf_.data(),
              p * ch * sizeof(int16_t));

  for (size_t i = 0; i < p; ++i) {
    const double w_up = static_cast<double>(i) / static_cast<double>(p);
    const double w_down = 1.0 - w_up;
    for (size_t c = 0; c < ch; ++c) {
      const double a = static_cast<double>(in_buf_[(p + i) * ch + c]);
      const double b = static_cast<double>(in_buf_[i * ch + c]);
      out_buf_[old_size + (p + i) * ch + c] =
          ClampSample(static_cast<int32_t>(std::lround(a * w_down + b * w_up)));
    }
  }

  const size_t consumed = p * ch;
  in_buf_.erase(in_buf_.begin(),
                in_buf_.begin() + static_cast<ptrdiff_t>(consumed));
}

void SonicStream::ProcessBuffer(bool flushing) {
  if (std::fabs(speed_ - 1.0f) < 0.001f) {
    if (!in_buf_.empty()) {
      out_buf_.insert(out_buf_.end(), in_buf_.begin(), in_buf_.end());
      in_buf_.clear();
    }
    return;
  }

  const int skip_periods =
      speed_ > 2.0f ? static_cast<int>(std::ceil(speed_)) - 1 : 1;
  const int min_required =
      flushing ? (2 * min_period_) : ((skip_periods + 1) * max_period_);

  while (true) {
    const int avail_frames =
        static_cast<int>(in_buf_.size() / static_cast<size_t>(channels_));
    if (avail_frames < min_required) break;

    if (speed_ > 1.0f && balance_ > 1.0) {
      const int verbatim = static_cast<int>(
          std::floor(balance_ / (static_cast<double>(speed_) - 1.0)));
      if (verbatim > 0) {
        const int max_copy = std::max(0, avail_frames - min_required);
        const int copy_n = std::min(verbatim, max_copy);
        if (copy_n > 0) {
          CopyFrames(copy_n);
          balance_ -=
              static_cast<double>(copy_n) * (static_cast<double>(speed_) - 1.0);
          continue;
        }
      }
    } else if (speed_ < 1.0f && balance_ < -1.0) {
      const int verbatim = static_cast<int>(
          std::floor((-balance_) / (1.0 - static_cast<double>(speed_))));
      if (verbatim > 0) {
        const int max_copy = std::max(0, avail_frames - min_required);
        const int copy_n = std::min(verbatim, max_copy);
        if (copy_n > 0) {
          CopyFrames(copy_n);
          balance_ +=
              static_cast<double>(copy_n) * (1.0 - static_cast<double>(speed_));
          continue;
        }
      }
    }

    const int analyze = std::min(avail_frames, max_period_ * 2);
    mono_scratch_.resize(static_cast<size_t>(analyze));
    if (channels_ == 1) {
      std::memcpy(mono_scratch_.data(), in_buf_.data(),
                  static_cast<size_t>(analyze) * sizeof(int16_t));
    } else {
      for (int i = 0; i < analyze; ++i) {
        int32_t sum = 0;
        for (int c = 0; c < channels_; ++c) {
          sum += in_buf_[static_cast<size_t>(i * channels_ + c)];
        }
        mono_scratch_[static_cast<size_t>(i)] =
            static_cast<int16_t>(sum / channels_);
      }
    }

    const int period = FindPitchPeriod(mono_scratch_.data(), analyze);
    if (speed_ > 1.0f) {
      const int need = period * (skip_periods + 1);
      if (avail_frames < need) break;
      SkipPitchPeriod(period, skip_periods);
      const double consumed = static_cast<double>(need);
      const double emitted = static_cast<double>(period);
      balance_ += consumed - static_cast<double>(speed_) * emitted;
    } else {
      const int need = period * 2;
      if (avail_frames < need) break;
      InsertPitchPeriod(period);
      const double consumed = static_cast<double>(period);
      const double emitted = static_cast<double>(period * 2);
      balance_ += consumed - static_cast<double>(speed_) * emitted;
    }
  }
}
