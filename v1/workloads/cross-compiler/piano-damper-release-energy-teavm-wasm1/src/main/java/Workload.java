import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Tracks string envelope decay and sympathetically coupled dampers through repeated pedal changes.
  private static final int[] amplitude = new int[88];
  private static final int[] target_amp = new int[88];
  private static final int[] release_tick = new int[88];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int performance = 0;
    while (performance < 45) {
      int note = 0;
      while (note < 88) {
        amplitude[note] = 0;
        release_tick[note] = 0;
        note = note + 1;
      }
      int tick = 0;
      while (tick < 240) {
        int attack = (17 * tick + 11 * performance) % 88;
        amplitude[attack] = 370 + (19 * tick + 17 * performance) % 600;
        release_tick[attack] = tick + 3 + tick % 17;
        int pedal = (tick / 7 + performance) % 5;
        note = 0;
        while (note < 88) {
          int level = amplitude[note];
          if (tick >= release_tick[note]) {
            level = level * (7 + pedal) / 13;
          } else {
            level = level * 17 / 19;
          }
          if (note >= 12 && pedal >= 3) {
            level = level + amplitude[note - 12] / 19;
          }
          target_amp[note] = level;
          note = note + 1;
        }
        note = 0;
        int envelope = 0;
        while (note < 88) {
          amplitude[note] = target_amp[note];
          envelope = envelope + amplitude[note] * (1 + note % 7);
          note = note + 1;
        }
        if (tick % 6 == 5) {
          digest = mix(digest, envelope);
        }
        tick = tick + 1;
      }
      performance = performance + 1;
    }
    return digest;
  }
}
