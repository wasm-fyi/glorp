// Fold benchmark outputs in the same order as the independent model.
static int mix(int digest, int value) {
  return (digest * 31 + value) % 16777213;
}

// Sobel gradients, non-maximum suppression and orientation histograms.
static int pixels[12288];
static int gradient[12288];
static int orientation[12288];
static int histogram[192];
static int absolute(int x) {
  if (x < 0) {
    return -x;
  }
  return x;
}
__attribute__((noinline)) static void reset_working_set(void) {
    __builtin_memset(histogram, 0, sizeof(histogram));
}

int benchmark(void) {
  int digest = 17;
  int frame = 0;
  while (frame < 14) {
    int i = 0;
    while (i < 12288) {
      int x = i % 128;
      int y = i / 128;
      pixels[i] = (x * x + y * 9 + frame * 21 + (x / 23) * (y / 14) * 71) % 256;
      gradient[i] = 0;
      i = i + 1;
    }
    reset_working_set();
    i = 192;
    int y = 1;
    while (y < 95) {
      int x = 1;
      while (x < 127) {
        int p = y * 128 + x;
        int a = pixels[p - 129];
        int b = pixels[p - 128];
        int c = pixels[p - 127];
        int d = pixels[p - 1];
        int f = pixels[p + 1];
        int g = pixels[p + 127];
        int h = pixels[p + 128];
        int j = pixels[p + 129];
        int gx = c + 2 * f + j - a - 2 * d - g;
        int gy = g + 2 * h + j - a - 2 * b - c;
        int ax = absolute(gx);
        int ay = absolute(gy);
        int dir = 0;
        if (ay * 2 < ax) {
          dir = 0;
        } else if (ax * 2 < ay) {
          dir = 1;
        } else if (gx * gy >= 0) {
          dir = 2;
        } else {
          dir = 3;
        }
        orientation[p] = dir;
        gradient[p] = ax + ay;
        x = x + 1;
      }
      y = y + 1;
    }
    y = 1;
    while (y < 95) {
      int x = 1;
      while (x < 127) {
        int p = y * 128 + x;
        int dir = orientation[p];
        int offset = 1;
        if (dir == 1) {
          offset = 128;
        } else if (dir == 2) {
          offset = 129;
        } else if (dir == 3) {
          offset = 127;
        }
        int weight = gradient[p];
        if (weight > gradient[p - offset] && weight >= gradient[p + offset]) {
          int bin = ((y / 16) * 8 + x / 16) * 4 + dir;
          histogram[bin] = histogram[bin] + weight;
        }
        x = x + 1;
      }
      y = y + 1;
    }
    i = 0;
    while (i < 192) {
      digest = mix(digest, histogram[i]);
      i = i + 1;
    }
    frame = frame + 1;
  }
  return digest;
}
