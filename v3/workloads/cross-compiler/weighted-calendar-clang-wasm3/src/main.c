// Fold benchmark outputs in the same order as the independent model.
static int mix(int digest, int value) {
  return (digest * 31 + value) % 16777213;
}

// Stable sort, binary-search predecessor index, DP and optimal job reconstruction.
static int start[384];
static int finish[384];
static int reward[384];
static int prev[384];
static int optimum[385];
static int take[384];
int benchmark(void) {
  int digest = 17;
  int calendar = 0;
  while (calendar < 60) {
    int i = 0;
    while (i < 384) {
      int s = (i * 941 + (i / 17) * 53 + calendar * 829) % 4096;
      int e = s + (i * i + calendar * 23) % 127 + 1;
      int w = (i * 127 + calendar * (i % 19)) % 281 + 1;
      int j = i;
      while (j > 0 && finish[j - 1] > e) {
        finish[j] = finish[j - 1];
        reward[j] = reward[j - 1];
        start[j] = start[j - 1];
        j = j - 1;
      }
      finish[j] = e;
      reward[j] = w;
      start[j] = s;
      i = i + 1;
    }
    optimum[0] = 0;
    i = 0;
    while (i < 384) {
      int lo = 0;
      int hi = i;
      while (lo < hi) {
        int mid = (lo + hi) / 2;
        if (finish[mid] <= start[i]) {
          lo = mid + 1;
        } else {
          hi = mid;
        }
      }
      prev[i] = lo;
      int gain = reward[i] + optimum[lo];
      take[i] = 0;
      optimum[i + 1] = optimum[i];
      if (gain > optimum[i]) {
        take[i] = 1;
        optimum[i + 1] = gain;
      }
      i = i + 1;
    }
    i = 384;
    digest = mix(digest, optimum[i]);
    while (i > 0) {
      int j = i - 1;
      if (take[j] != 0) {
        digest = mix(digest, start[j]);
        digest = mix(digest, finish[j]);
        i = prev[j];
      } else {
        i = j;
      }
    }
    calendar = calendar + 1;
  }
  return digest;
}
