// Fold benchmark outputs in the same order as the independent model.
static int mix(int digest, int value) {
  return (digest * 31 + value) % 16777213;
}

// Places map labels at candidate anchors while scoring overlap, viewport clipping and crowding.
static int occupancy[3072];
static int weight_map[3072];
static int feature_x[176];
static int feature_y[176];
__attribute__((noinline)) static void reset_working_set(void) {
    __builtin_memset(occupancy, 0, sizeof(occupancy));
}

int benchmark(void) {
  int digest = 17;
  int map_tile = 0;
  while (map_tile < 18) {
    reset_working_set();
    int pos = 0;
    while (pos < 3072) {
      int col = pos % 64;
      int row = pos / 64;
      weight_map[pos] = (col * 17 + row * 29 + map_tile * 47 + (col / 7) * (row / 5) * 13) % 11;
      pos = pos + 1;
    }
    int feature = 0;
    while (feature < 176) {
      int x = (feature * 73 + (feature / 13) * map_tile * 17 + map_tile * 19) % 64;
      int y = (feature * 31 + (feature / 11) * map_tile * 17 + map_tile * 73) % 48;
      if ((feature + map_tile) % 5 < 3) {
        x = 21 + (feature * 97 + map_tile * 17) % 24;
        y = 12 + (feature * 53 + map_tile * 43) % 21;
      }
      feature_x[feature] = x;
      feature_y[feature] = y;
      occupancy[y * 64 + x] = occupancy[y * 64 + x] + 1;
      feature = feature + 1;
    }
    feature = 0;
    while (feature < 176) {
      int width = 4 + (feature * 13 + map_tile * 17) % 18;
      int height = 2 + (feature * 43 + map_tile * 31) % 5;
      int chosen = 8;
      int best_x = 0;
      int best_y = 0;
      int winning = 1000000;
      int anchor = 0;
      while (anchor < 8) {
        int left = feature_x[feature];
        int top = feature_y[feature];
        if (anchor % 4 == 0) {
          left = left + 2;
        } else if (anchor % 4 == 1) {
          left = left - width - 1;
        } else if (anchor % 4 == 2) {
          left = left - width / 2;
        } else {
          left = left - width / 3;
        }
        if (anchor < 4) {
          top = top + 1;
        } else {
          top = top - height - 1;
        }
        if (left >= 0 && top >= 0 && left + width <= 64 && top + height <= 48) {
          int score = anchor;
          int row = 0;
          while (row < height) {
            int col = 0;
            while (col < width) {
              pos = (top + row) * 64 + left + col;
              score = score + weight_map[pos] + occupancy[pos] * 31;
              col = col + 1;
            }
            row = row + 1;
          }
          if (score < winning) {
            winning = score;
            chosen = anchor;
            best_x = left;
            best_y = top;
          }
        }
        anchor = anchor + 1;
      }
      digest = mix(digest, chosen);
      if (chosen < 8) {
        int row = 0;
        while (row < height) {
          int col = 0;
          while (col < width) {
            pos = (best_y + row) * 64 + best_x + col;
            occupancy[pos] = occupancy[pos] + 1;
            col = col + 1;
          }
          row = row + 1;
        }
        digest = mix(digest, winning);
        digest = mix(digest, best_y * 64 + best_x);
      }
      feature = feature + 1;
    }
    map_tile = map_tile + 1;
  }
  return digest;
}
