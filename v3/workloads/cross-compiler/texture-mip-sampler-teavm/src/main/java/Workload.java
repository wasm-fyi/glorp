import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Builds two image mip levels and evaluates subpixel bilinear samples along deterministic camera paths.
  private static final int[] texels = new int[4096];
  private static final int[] mip_one = new int[1024];
  private static final int[] mip_two = new int[256];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int mip_case = 0;
    while (mip_case < 28) {
      int pos = 0;
      while (pos < 4096) {
        int x = pos % 64;
        int y = pos / 64;
        texels[pos] = (x * 73 + y * 43 + mip_case * 29 + (x / 9) * (y / 5) * 67) % 256;
        pos = pos + 1;
      }
      pos = 0;
      while (pos < 1024) {
        int base = (pos / 32) * 128 + (pos % 32) * 2;
        mip_one[pos] = (texels[base] + texels[base + 1] + texels[base + 64] + texels[base + 65] + 2) / 4;
        pos = pos + 1;
      }
      pos = 0;
      while (pos < 256) {
        int base = (pos / 16) * 64 + (pos % 16) * 2;
        mip_two[pos] = (mip_one[base] + mip_one[base + 1] + mip_one[base + 32] + mip_one[base + 33] + 2) / 4;
        pos = pos + 1;
      }
      int sample = 0;
      while (sample < 8192) {
        int x_fp = (sample * (97 + mip_case % 11) + (sample / 37) * 71 + mip_case * 19) % 4096;
        int y_fp = (sample * (59 + mip_case % 17) + (sample / 23) * 131 + mip_case * 37) % 4096;
        int level = (sample * 13 + mip_case * 7 + (sample / 89) * 31) % 3;
        int band = 64;
        if (level == 1) {
          band = 32;
        } else if (level == 2) {
          band = 16;
        }
        int scale = 64 / band;
        x_fp = x_fp / scale;
        y_fp = y_fp / scale;
        int x = x_fp / 64;
        int y = y_fp / 64;
        int xf = x_fp % 64;
        int yf = y_fp % 64;
        int r = (x + 1) % band;
        int b = (y + 1) % band;
        int a00 = 0;
        int a01 = 0;
        int a10 = 0;
        int a11 = 0;
        if (level == 0) {
          a00 = texels[y * band + x];
          a01 = texels[y * band + r];
          a10 = texels[b * band + x];
          a11 = texels[b * band + r];
        } else if (level == 1) {
          a00 = mip_one[y * band + x];
          a01 = mip_one[y * band + r];
          a10 = mip_one[b * band + x];
          a11 = mip_one[b * band + r];
        } else {
          a00 = mip_two[y * band + x];
          a01 = mip_two[y * band + r];
          a10 = mip_two[b * band + x];
          a11 = mip_two[b * band + r];
        }
        int top = a00 * (64 - xf) + a01 * xf;
        int bottom = a10 * (64 - xf) + a11 * xf;
        int value = (top * (64 - yf) + bottom * yf + 2048) / 4096;
        digest = mix(digest, value);
        sample = sample + 1;
      }
      mip_case = mip_case + 1;
    }
    return digest;
  }
}
