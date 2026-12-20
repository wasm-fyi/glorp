import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Weighted edit distance and edit-script reconstruction for document revisions.
  private static final int[] left = new int[320];
  private static final int[] right = new int[301];
  private static final int[] score = new int[97263];
  private static final int[] step = new int[97263];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int revision = 0;
    while (revision < 12) {
      int i = 0;
      while (i < 320) {
        left[i] = ((i / 7) * 8191 + i * 131 + revision * (i % 43)) % 79;
        i = i + 1;
      }
      int j = 0;
      while (j < 301) {
        right[j] = left[j + (j / 63) * 3];
        if ((j + revision) % 11 == 0) {
          right[j] = (right[j] + j) % 79;
        }
        j = j + 1;
      }
      i = 0;
      while (i <= 320) {
        score[i * 302] = i * 3;
        step[i * 302] = 1;
        i = i + 1;
      }
      j = 0;
      while (j <= 301) {
        score[j] = j * 4;
        step[j] = 2;
        j = j + 1;
      }
      i = 1;
      while (i <= 320) {
        j = 1;
        while (j <= 301) {
          int cell = i * 302 + j;
          int subCost = 6;
          if (left[i - 1] == right[j - 1]) {
            subCost = 0;
          }
          int best = score[cell - 303] + subCost;
          int move = 0;
          if (score[cell - 302] + 3 < best) {
            best = score[cell - 302] + 3;
            move = 1;
          }
          if (score[cell - 1] + 4 < best) {
            best = score[cell - 1] + 4;
            move = 2;
          }
          score[cell] = best;
          step[cell] = move;
          j = j + 1;
        }
        i = i + 1;
      }
      i = 320;
      j = 301;
      digest = mix(digest, score[i * 302 + j]);
      while (i != 0 || j != 0) {
        int move = step[i * 302 + j];
        digest = mix(digest, move);
        if (move != 2) {
          i = i - 1;
        }
        if (move != 1) {
          j = j - 1;
        }
      }
      revision = revision + 1;
    }
    return digest;
  }
}
