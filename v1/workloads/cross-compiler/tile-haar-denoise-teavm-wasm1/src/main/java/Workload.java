import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Performs three levels of reversible integer Haar lifting and hard-threshold denoising on tiled scanner images.
  private static final int[] image = new int[4096];
  private static final int[] lifting = new int[64];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int tile = 0;
    while (tile < 28) {
      int pos = 0;
      while (pos < 4096) {
        int y = pos / 64;
        int x = pos % 64;
        image[pos] = (x * 13 + y * 17 + (x / 9) * (y / 13) * 71 + tile * 19) % 257 + (x * y * 31 + tile) % 23;
        pos = pos + 1;
      }
      int span = 64;
      while (span > 8) {
        int axis = 0;
        while (axis < 2) {
          int scan = 0;
          while (scan < span) {
            int starting = scan * 64;
            int stride = 1;
            if (axis == 1) {
              starting = scan;
              stride = 64;
            }
            int pair = 0;
            int half = span / 2;
            while (pair < half) {
              int p = starting + pair * 2 * stride;
              int a = image[p];
              int d = image[p + stride] - a;
              lifting[pair] = a + d / 2;
              lifting[pair + half] = d;
              pair = pair + 1;
            }
            int pixel = 0;
            while (pixel < span) {
              image[starting + pixel * stride] = lifting[pixel];
              pixel = pixel + 1;
            }
            scan = scan + 1;
          }
          axis = axis + 1;
        }
        span = span / 2;
      }
      pos = 0;
      while (pos < 4096) {
        if (pos / 64 >= 8 || pos % 64 >= 8) {
          int detail = image[pos];
          if (detail > -13 && detail < 13) {
            image[pos] = 0;
          }
        }
        pos = pos + 1;
      }
      span = 16;
      while (span <= 64) {
        int axis = 0;
        while (axis < 2) {
          int scan = 0;
          while (scan < span) {
            int starting = scan;
            int stride = 64;
            if (axis == 1) {
              starting = scan * 64;
              stride = 1;
            }
            int pair = 0;
            int half = span / 2;
            while (pair < half) {
              int avg = image[starting + pair * stride];
              int d = image[starting + (pair + half) * stride];
              int a = avg - d / 2;
              lifting[2 * pair] = a;
              lifting[2 * pair + 1] = a + d;
              pair = pair + 1;
            }
            int pixel = 0;
            while (pixel < span) {
              image[starting + pixel * stride] = lifting[pixel];
              pixel = pixel + 1;
            }
            scan = scan + 1;
          }
          axis = axis + 1;
        }
        span = span * 2;
      }
      pos = 0;
      while (pos < 4096) {
        digest = mix(digest, image[pos] + 1024);
        pos = pos + 1;
      }
      tile = tile + 1;
    }
    return digest;
  }
}
