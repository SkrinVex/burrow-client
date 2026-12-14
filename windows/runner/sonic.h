#ifndef RUNNER_SONIC_H_
#define RUNNER_SONIC_H_

#include <cstdint>
#include <vector>

// Потоковый time-scaler (WSOLA/PICOLA) для изменения скорости речи без искажения высоты тона.
class SonicStream {
 public:
  SonicStream(int sample_rate, int channels);

  void SetSpeed(float speed);
  float speed() const { return speed_; }

  void WriteShort(const int16_t* samples, int num_frames);
  int ReadShort(int16_t* out, int max_frames);
  int Available() const;
  void Flush();
  void Reset();

 private:
  int FindPitchPeriod(const int16_t* mono, int available_frames) const;
  void ProcessBuffer(bool flushing);
  void SkipPitchPeriod(int period, int skip_periods);
  void InsertPitchPeriod(int period);
  void CopyFrames(int count);

  int sample_rate_;
  int channels_;
  int min_period_;
  int max_period_;
  float speed_ = 1.0f;
  double balance_ = 0.0;

  std::vector<int16_t> in_buf_;
  std::vector<int16_t> out_buf_;
  size_t out_read_pos_ = 0;
  std::vector<int16_t> mono_scratch_;
};

#endif  // RUNNER_SONIC_H_
