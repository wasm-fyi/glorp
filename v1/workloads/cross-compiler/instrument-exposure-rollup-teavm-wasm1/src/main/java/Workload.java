import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Accumulates optical exposure and saturation counts over masked tiles from a bank of inspection sensors.
  private static final int[] luminance = new int[20480];
  private static final int[] usable = new int[20480];
  private static final int[] tile_exposure = new int[80];
  private static final int[] tile_saturation = new int[80];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int frame = 0;
    while (frame < 18) {
      int i = 0;
      while (i < 20480) {
        int x = i % 160;
        int y = i / 160;
        luminance[i] = (x * 31 + y * 19 + x * y * 13 + (x / 17) * frame * 47) % 1024;
        int mask_value = 1;
        if ((x * 11 + y * 17 + frame * 31) % 73 < 7) {
          mask_value = 0;
        }
        usable[i] = mask_value;
        i = i + 1;
      }
      i = 0;
      while (i < 80) {
        tile_exposure[i] = 0;
        tile_saturation[i] = 0;
        i = i + 1;
      }
      i = 0;
      while (i < 20480) {
        int x = i % 160;
        int y = i / 160;
        int tile = (x / 16) + 10 * (y / 16);
        int reading = luminance[i];
        tile_exposure[tile] = tile_exposure[tile] + reading * usable[i];
        if (reading >= 984 && usable[i] > 0) {
          tile_saturation[tile] = tile_saturation[tile] + 1;
        }
        i = i + 1;
      }
      i = 0;
      while (i < 80) {
        digest = mix(digest, tile_exposure[i]);
        digest = mix(digest, tile_saturation[i]);
        i = i + 1;
      }
      frame = frame + 1;
    }
    return digest;
  }
}
