import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Solves minimum-cost device-to-dock assignment with successive shortest augmenting paths and dual potentials.
  private static final int[] cost_matrix = new int[4225];
  private static final int[] row_potential = new int[65];
  private static final int[] col_potential = new int[65];
  private static final int[] assignment = new int[65];
  private static final int[] predecessor = new int[65];
  private static final int[] best_slack = new int[65];
  private static final int[] visited = new int[65];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int shift_id = 0;
    while (shift_id < 22) {
      int row = 0;
      while (row <= 64) {
        assignment[row] = 0;
        row_potential[row] = 0;
        col_potential[row] = 0;
        int col = 1;
        while (col <= 64) {
          int distance = row - col;
          int congestion = (row * 19 + col * 31 + shift_id * 13) % 103;
          cost_matrix[row * 65 + col] = distance * distance + congestion + (row * col + shift_id) % 127;
          col = col + 1;
        }
        row = row + 1;
      }
      row = 1;
      while (row <= 64) {
        assignment[0] = row;
        int cursor = 0;
        int col = 0;
        while (col <= 64) {
          visited[col] = 0;
          best_slack[col] = 1000000;
          col = col + 1;
        }
        int searching = 1;
        while (searching > 0) {
          visited[cursor] = 1;
          int candidate_row = assignment[cursor];
          int increment = 1000000;
          int next_cursor = 0;
          col = 1;
          while (col <= 64) {
            if (visited[col] == 0) {
              int reduced = cost_matrix[candidate_row * 65 + col] - row_potential[candidate_row] - col_potential[col];
              if (reduced < best_slack[col]) {
                best_slack[col] = reduced;
                predecessor[col] = cursor;
              }
              if (best_slack[col] < increment) {
                increment = best_slack[col];
                next_cursor = col;
              }
            }
            col = col + 1;
          }
          col = 0;
          while (col <= 64) {
            if (visited[col] > 0) {
              int assigned_row = assignment[col];
              row_potential[assigned_row] = row_potential[assigned_row] + increment;
              col_potential[col] = col_potential[col] - increment;
            } else {
              best_slack[col] = best_slack[col] - increment;
            }
            col = col + 1;
          }
          cursor = next_cursor;
          if (assignment[cursor] == 0) {
            searching = 0;
          }
        }
        while (cursor > 0) {
          int previous_col = predecessor[cursor];
          assignment[cursor] = assignment[previous_col];
          cursor = previous_col;
        }
        row = row + 1;
      }
      int col = 1;
      int total = 0;
      while (col <= 64) {
        row = assignment[col];
        total = total + cost_matrix[row * 65 + col];
        col = col + 1;
      }
      digest = mix(digest, total);
      shift_id = shift_id + 1;
    }
    return digest;
  }
}
