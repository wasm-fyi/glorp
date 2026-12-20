// Fold benchmark outputs in the same order as the independent model.
static int mix(int digest, int value) {
  return (digest * 31 + value) % 16777213;
}

// Repairs short sensor impulses using two-level rolling histograms and median-centered deviation thresholds.
static int window[128];
static int histogram[256];
static int buckets[16];
__attribute__((noinline)) static void reset_working_set(void) {
    __builtin_memset(histogram, 0, sizeof(histogram));
}

int benchmark(void) {
  int digest = 17;
  int channel = 0;
  while (channel < 28) {
    reset_working_set();
    int value = 256;
    int group = 0;
    while (group < 16) {
      buckets[group] = 0;
      group = group + 1;
    }
    int sample = 0;
    int corrected = 0;
    while (sample < 4096) {
      int center = 80 + ((sample / 17) * 19 + channel * 17) % 95;
      int reading = center + (sample * 97 + channel * 73) % 37 - 18;
      if ((sample * 53 + channel * 47 + (sample / 13) * 19) % 83 < 6) {
        reading = (sample * 97 + channel * 19) % 256;
      }
      int cursor = sample % 128;
      int count = sample + 1;
      if (sample >= 128) {
        int dropped = window[cursor];
        histogram[dropped] = histogram[dropped] - 1;
        group = dropped / 16;
        buckets[group] = buckets[group] - 1;
        count = 128;
      }
      window[cursor] = reading;
      histogram[reading] = histogram[reading] + 1;
      group = reading / 16;
      buckets[group] = buckets[group] + 1;
      int rank = (count + 1) / 2;
      group = 0;
      while (rank > buckets[group]) {
        rank = rank - buckets[group];
        group = group + 1;
      }
      int median = 16 * group;
      while (rank > histogram[median]) {
        rank = rank - histogram[median];
        median = median + 1;
      }
      int diff = reading - median;
      if (diff < 0) {
        diff = 0 - diff;
      }
      if (diff > 43 + channel % 11) {
        corrected = corrected + 1;
        reading = median;
      }
      digest = mix(digest, reading);
      sample = sample + 1;
    }
    digest = mix(digest, corrected);
    channel = channel + 1;
  }
  return digest;
}
