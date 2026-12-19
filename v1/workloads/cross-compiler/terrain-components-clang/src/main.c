// Fold benchmark outputs in the same order as the independent model.
static int mix(int digest, int value) {
  return (digest * 31 + value) % 16777213;
}

// Union-find labeling of islands in tiled categorical terrain with per-region bounds.
static int label[9600];
static int size[9600];
static int mins[9600];
static int maxs[9600];
static int root(int x) {
  int node = x;
  while (label[node] != node) {
    label[node] = label[label[node]];
    node = label[node];
  }
  return node;
}
static int merge(int first, int second) {
  int a = root(first);
  int b = root(second);
  if (a != b) {
    if (size[b] > size[a] || (size[b] == size[a] && b < a)) {
      int temp = a;
      a = b;
      b = temp;
    }
    label[b] = a;
    size[a] = size[a] + size[b];
    if (mins[b] < mins[a]) {
      mins[a] = mins[b];
    }
    if (maxs[b] > maxs[a]) {
      maxs[a] = maxs[b];
    }
  }
  return 0;
}
static int land(int p, int season) {
  int x = p % 120;
  int y = p / 120;
  return (((x / 9) * (y / 7) * 5 + (x * 79 + y * 43 + season * 37) % 53) % 37) / 17;
}
int benchmark(void) {
  int digest = 17;
  int season = 0;
  while (season < 30) {
    int p = 0;
    while (p < 9600) {
      label[p] = p;
      size[p] = 1;
      mins[p] = p;
      maxs[p] = p;
      p = p + 1;
    }
    p = 0;
    while (p < 9600) {
      int h = land(p, season);
      if (h != 0) {
        if (p % 120 != 0 && land(p - 1, season) == h) {
          merge(p, p - 1);
        }
        if (p >= 120 && land(p - 120, season) == h) {
          merge(p, p - 120);
        }
      }
      p = p + 1;
    }
    p = 0;
    while (p < 9600) {
      if (land(p, season) != 0) {
        int r = root(p);
        if (p == mins[r]) {
          digest = mix(digest, p);
          digest = mix(digest, size[r]);
          digest = mix(digest, maxs[r]);
        }
      }
      p = p + 1;
    }
    season = season + 1;
  }
  return digest;
}
