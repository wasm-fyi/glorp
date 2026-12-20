// Fold benchmark outputs in the same order as the independent model.
static int mix(int digest, int value) {
  return (digest * 31 + value) % 16777213;
}

// Selects a 16-color palette with weighted mixture splitting and remaps pixels by nearest color.
static int pixels[4096];
static int weights[512];
static int group_lo[16];
static int group_hi[16];
static int palette[16];
__attribute__((noinline)) static void reset_working_set(void) {
    __builtin_memset(weights, 0, sizeof(weights));
}

int benchmark(void) {
  int digest = 17;
  int frame = 0;
  while (frame < 28) {
    reset_working_set();
    int index = 512;
    index = 0;
    while (index < 4096) {
      int x = index % 64;
      int y = index / 64;
      int r = (x / 9 + y / 15 + frame * 31 + index % 5) % 8;
      int g = (y / 6 + x / 11 + frame * 17 + index % 7) % 8;
      int b = (x / 11 + y / 13 + frame * 13 + index % 3) % 8;
      int packed = r * 64 + g * 8 + b;
      pixels[index] = packed;
      weights[packed] = weights[packed] + 1;
      index = index + 1;
    }
    group_lo[0] = 0;
    group_hi[0] = 511;
    int groups = 1;
    while (groups < 16) {
      int selected = 0;
      int best = 0;
      int group_id = 0;
      while (group_id < groups) {
        int lo = group_lo[group_id];
        int hi = group_hi[group_id];
        int count = 0;
        int color = lo;
        while (color <= hi) {
          count = count + weights[color];
          color = color + 1;
        }
        int cost = count * (hi - lo);
        if (cost > best) {
          best = cost;
          selected = group_id;
        }
        group_id = group_id + 1;
      }
      int lo = group_lo[selected];
      int hi = group_hi[selected];
      int count = 0;
      int color = lo;
      while (color <= hi) {
        count = count + weights[color];
        color = color + 1;
      }
      color = lo;
      int left_count = weights[color];
      while (2 * left_count < count && color < hi - 1) {
        color = color + 1;
        left_count = left_count + weights[color];
      }
      group_hi[selected] = color;
      group_lo[groups] = color + 1;
      group_hi[groups] = hi;
      groups = groups + 1;
    }
    int group_id = 0;
    while (group_id < groups) {
      int color = group_lo[group_id];
      int count = 0;
      int sr = 0;
      int sg = 0;
      int sb = 0;
      while (color <= group_hi[group_id]) {
        int weight = weights[color];
        count = count + weight;
        sr = sr + weight * (color / 64);
        sg = sg + weight * ((color / 8) % 8);
        sb = sb + weight * (color % 8);
        color = color + 1;
      }
      palette[group_id] = 0;
      if (count > 0) {
        palette[group_id] = (sr / count) * 64 + (sg / count) * 8 + sb / count;
      }
      digest = mix(digest, palette[group_id]);
      group_id = group_id + 1;
    }
    index = 0;
    while (index < 4096) {
      int color = pixels[index];
      int r = color / 64;
      int g = (color / 8) % 8;
      int b = color % 8;
      int distance = 1000;
      int nearest = 0;
      group_id = 0;
      while (group_id < groups) {
        color = palette[group_id];
        int dr = r - color / 64;
        int dg = g - (color / 8) % 8;
        int db = b - color % 8;
        int error_value = dr * dr * 2 + dg * dg * 3 + db * db;
        if (error_value < distance) {
          distance = error_value;
          nearest = group_id;
        }
        group_id = group_id + 1;
      }
      digest = mix(digest, nearest);
      index = index + 1;
    }
    frame = frame + 1;
  }
  return digest;
}
