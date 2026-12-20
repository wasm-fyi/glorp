import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Applies sparse normal equations with row weights and regularization to successive reconstruction frames.
  private static final int[] column_index = new int[5120];
  private static final int[] matrix_entry = new int[5120];
  private static final int[] row_starts = new int[641];
  private static final int[] projection = new int[640];
  private static final int[] estimate = new int[512];
  private static final int[] gradient = new int[512];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int frame = 0;
    while (frame < 18) {
      int row = 0;
      int used = 0;
      while (row < 640) {
        row_starts[row] = used;
        int count = 2 + (row * 19 + frame * 11) % 7;
        int entry = 0;
        while (entry < count) {
          column_index[used] = (row * 17 + entry * entry * 23 + frame * 7) % 512;
          matrix_entry[used] = 1 + (row * 13 + entry * 29 + frame) % 11;
          used = used + 1;
          entry = entry + 1;
        }
        projection[row] = 0;
        row = row + 1;
      }
      row_starts[640] = used;
      int column = 0;
      while (column < 512) {
        estimate[column] = (column * 97 + frame * 19) % 251;
        gradient[column] = 0;
        column = column + 1;
      }
      int iteration = 0;
      while (iteration < 24) {
        row = 0;
        while (row < 640) {
          int entry = row_starts[row];
          int end_row = row_starts[row + 1];
          int s = 0;
          while (entry < end_row) {
            column = column_index[entry];
            s = s + matrix_entry[entry] * estimate[column];
            entry = entry + 1;
          }
          projection[row] = s * (1 + row % 5);
          row = row + 1;
        }
        row = 0;
        while (row < 640) {
          int entry = row_starts[row];
          int end_row = row_starts[row + 1];
          while (entry < end_row) {
            column = column_index[entry];
            gradient[column] = gradient[column] + matrix_entry[entry] * projection[row];
            entry = entry + 1;
          }
          row = row + 1;
        }
        column = 0;
        while (column < 512) {
          int corrected = gradient[column] + 97 * estimate[column];
          estimate[column] = (corrected / 37 + column * 17) % 251;
          gradient[column] = 0;
          column = column + 1;
        }
        iteration = iteration + 1;
      }
      column = 0;
      while (column < 512) {
        digest = mix(digest, estimate[column]);
        column = column + 1;
      }
      row = 0;
      while (row < 640) {
        digest = mix(digest, projection[row]);
        row = row + 1;
      }
      frame = frame + 1;
    }
    return digest;
  }
}
