import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Chooses playable four-part chord voicings with phrase anchors, hand-span limits, and smooth movement.
  private static final int[] candidate_low = new int[96];
  private static final int[] candidate_high = new int[96];
  private static final int[] previous_score = new int[96];
  private static final int[] next_score = new int[96];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int piece = 0;
    while (piece < 28) {
      int item = 0;
      while (item < 96) {
        candidate_low[item] = 0;
        candidate_high[item] = 0;
        previous_score[item] = 0;
        item = item + 1;
      }
      int beat = 0;
      while (beat < 384) {
        int root = (beat * 17 + beat / 5 * 3 + piece * 11) % 12;
        int quality = (beat / 7 + piece * 11) % 4;
        int phrase = beat % 16;
        item = 0;
        while (item < 96) {
          int low = 39 + root + (item * 7 + piece * 11) % 25;
          int high = low + 7 + (quality * 71 + item * 17) % 22;
          int score = 1000000;
          if (high - low <= 22 && high < 92) {
            int local_cost = (high / 3 + low / 5 + quality * 17) % 23;
            if (phrase == 15 && item % 4 != 0) {
              local_cost = local_cost + 47;
            }
            if (beat == 0) {
              score = local_cost;
            } else {
              int previous = 0;
              while (previous < 96) {
                int lower_jump = low - candidate_low[previous];
                int upper_jump = high - candidate_high[previous];
                if (lower_jump < 0) {
                  lower_jump = 0 - lower_jump;
                }
                if (upper_jump < 0) {
                  upper_jump = 0 - upper_jump;
                }
                int step = previous_score[previous] + 3 * lower_jump + 5 * upper_jump + local_cost;
                if (lower_jump + upper_jump < 21 && step < score) {
                  score = step;
                }
                previous = previous + 1;
              }
            }
          }
          next_score[item] = score;
          item = item + 1;
        }
        int best = 1000000;
        item = 0;
        while (item < 96) {
          candidate_low[item] = 39 + root + (item * 7 + piece * 11) % 25;
          candidate_high[item] = candidate_low[item] + 7 + (quality * 71 + item * 17) % 22;
          previous_score[item] = next_score[item];
          if (next_score[item] < best) {
            best = next_score[item];
          }
          item = item + 1;
        }
        digest = mix(digest, best);
        beat = beat + 1;
      }
      piece = piece + 1;
    }
    return digest;
  }
}
