module main;
extern fn void glorp_bulk_fill(void* dst, int value, usz len);
extern fn void glorp_bulk_copy(void* dst, void* source, usz len);

int[6305] summed;
int[6305] squared;
int[6144] sampled;

// Fold benchmark outputs in the same order as the independent model.
fn int mix(int digest, int value) {
  return (digest * 31 + value) % 16777213;
}
// Binarizes unevenly illuminated document scans using integral sums, local variances and row run lengths.
fn int benchmark() @export("benchmark") {
  int digest = 17;
  int scan_id = 0;
  while (scan_id < 32) {
    glorp_bulk_fill(&summed[0], 0, (usz)(97 * 4));
    glorp_bulk_fill(&squared[0], 0, (usz)(97 * 4));
    int x = 97;
    int y = 0;
    while (y < 64) {
      int row_sum = 0;
      int row_square = 0;
      summed[(y + 1) * 97] = 0;
      squared[(y + 1) * 97] = 0;
      x = 0;
      while (x < 96) {
        int pixel = 126 + (x * 13 + 19 * (y / 11) + 7 * scan_id) % 113;
        if ((x + y * 7 + (scan_id / 2) * 13) % 31 < 8) {
          pixel = pixel / 3 + (x * y) % 19;
        }
        sampled[y * 96 + x] = pixel;
        row_sum = row_sum + pixel;
        row_square = row_square + pixel * pixel;
        summed[(y + 1) * 97 + x + 1] = row_sum + summed[y * 97 + x + 1];
        squared[(y + 1) * 97 + x + 1] = row_square + squared[y * 97 + x + 1];
        x = x + 1;
      }
      y = y + 1;
    }
    y = 0;
    while (y < 64) {
      x = 0;
      int run = 0;
      while (x < 96) {
        int left = 0;
        int right = 96;
        int top = 0;
        int bottom = 64;
        if (x >= 5) {
          left = x - 5;
        }
        if (x < 90) {
          right = x + 6;
        }
        if (y >= 4) {
          top = y - 4;
        }
        if (y < 59) {
          bottom = y + 5;
        }
        int area = (right - left) * (bottom - top);
        int ul = top * 97 + left;
        int ur = top * 97 + right;
        int ll = bottom * 97 + left;
        int lr = bottom * 97 + right;
        int local_sum = summed[lr] + summed[ul] - summed[ur] - summed[ll];
        int local_square = squared[lr] + squared[ul] - squared[ur] - squared[ll];
        int avg = local_sum / area;
        int spread = local_square / area - avg * avg;
        int cut = avg - 9;
        if (spread > 2600) {
          cut = avg - 18;
        }
        if (sampled[y * 96 + x] < cut) {
          run = run + 1;
        } else if (run > 0) {
          digest = mix(digest, (x - run) * 128 + run);
          run = 0;
        }
        x = x + 1;
      }
      if (run > 0) {
        digest = mix(digest, (96 - run) * 128 + run);
      }
      digest = mix(digest, 16384 + y);
      y = y + 1;
    }
    scan_id = scan_id + 1;
  }
  return digest;
}
