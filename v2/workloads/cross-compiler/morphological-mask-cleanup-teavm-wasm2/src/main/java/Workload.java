import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Removes speckle and bridges small gaps in binary coverage masks with alternating cross stencils.
  private static final int[] coverage_mask = new int[4096];
  private static final int[] pending_mask = new int[4096];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int frame = 0;
    while (frame < 25) {
      int pixel = 0;
      while (pixel < 4096) {
        int x = pixel % 64;
        int y = pixel / 64;
        int footprint = ((x / 9) * (y / 7) + frame * (y / 11) + x * 3 + y * 5) % 47;
        int assigned = 0;
        if (footprint < 18 || ((x + y + frame) % 16 < 10 && (x + 3 * y + frame) % 37 < 25)) {
          assigned = 1;
        }
        if ((x * 13 + y * 19 + frame * 17) % 61 < 4) {
          assigned = 1 - assigned;
        }
        coverage_mask[pixel] = assigned;
        pixel = pixel + 1;
      }
      int phase = 0;
      while (phase < 4) {
        pixel = 0;
        while (pixel < 4096) {
          int count = coverage_mask[pixel];
          if (pixel % 64 > 0) {
            count = count + coverage_mask[pixel - 1];
          }
          if (pixel % 64 < 63) {
            count = count + coverage_mask[pixel + 1];
          }
          if (pixel >= 64) {
            count = count + coverage_mask[pixel - 64];
          }
          if (pixel < 4032) {
            count = count + coverage_mask[pixel + 64];
          }
          int assigned = 0;
          if (phase == 0 || phase == 3) {
            if (count == 5) {
              assigned = 1;
            }
          } else {
            if (count > 0) {
              assigned = 1;
            }
          }
          pending_mask[pixel] = assigned;
          pixel = pixel + 1;
        }
        pixel = 0;
        while (pixel < 4096) {
          coverage_mask[pixel] = pending_mask[pixel];
          pixel = pixel + 1;
        }
        phase = phase + 1;
      }
      int y = 0;
      while (y < 64) {
        int x = 0;
        int runs = 0;
        int prev = 0;
        int pixels = 0;
        while (x < 64) {
          int value = coverage_mask[y * 64 + x];
          if (value > prev) {
            runs = runs + 1;
          }
          pixels = pixels + value;
          prev = value;
          x = x + 1;
        }
        digest = mix(digest, 65 * runs + pixels);
        y = y + 1;
      }
      frame = frame + 1;
    }
    return digest;
  }
}
