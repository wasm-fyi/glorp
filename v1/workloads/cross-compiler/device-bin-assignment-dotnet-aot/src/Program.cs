using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Solves minimum-cost device-to-dock assignment with successive shortest augmenting paths and dual potentials.
    private static readonly int[] cost_matrix = new int[4225];
    private static readonly int[] row_potential = new int[65];
    private static readonly int[] col_potential = new int[65];
    private static readonly int[] assignment = new int[65];
    private static readonly int[] predecessor = new int[65];
    private static readonly int[] best_slack = new int[65];
    private static readonly int[] visited = new int[65];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var shift_id = 0;
      while (shift_id < 22) {
        var row = 0;
        while (row <= 64) {
          assignment[row] = 0;
          row_potential[row] = 0;
          col_potential[row] = 0;
          var col = 1;
          while (col <= 64) {
            var distance = row - col;
            var congestion = (row * 19 + col * 31 + shift_id * 13) % 103;
            cost_matrix[row * 65 + col] = distance * distance + congestion + (row * col + shift_id) % 127;
            col = col + 1;
          }
          row = row + 1;
        }
        row = 1;
        while (row <= 64) {
          assignment[0] = row;
          var cursor = 0;
          var col_2 = 0;
          while (col_2 <= 64) {
            visited[col_2] = 0;
            best_slack[col_2] = 1000000;
            col_2 = col_2 + 1;
          }
          var searching = 1;
          while (searching > 0) {
            visited[cursor] = 1;
            var candidate_row = assignment[cursor];
            var increment = 1000000;
            var next_cursor = 0;
            col_2 = 1;
            while (col_2 <= 64) {
              if (visited[col_2] == 0) {
                var reduced = cost_matrix[candidate_row * 65 + col_2] - row_potential[candidate_row] - col_potential[col_2];
                if (reduced < best_slack[col_2]) {
                  best_slack[col_2] = reduced;
                  predecessor[col_2] = cursor;
                }
                if (best_slack[col_2] < increment) {
                  increment = best_slack[col_2];
                  next_cursor = col_2;
                }
              }
              col_2 = col_2 + 1;
            }
            col_2 = 0;
            while (col_2 <= 64) {
              if (visited[col_2] > 0) {
                var assigned_row = assignment[col_2];
                row_potential[assigned_row] = row_potential[assigned_row] + increment;
                col_potential[col_2] = col_potential[col_2] - increment;
              } else {
                best_slack[col_2] = best_slack[col_2] - increment;
              }
              col_2 = col_2 + 1;
            }
            cursor = next_cursor;
            if (assignment[cursor] == 0) {
              searching = 0;
            }
          }
          while (cursor > 0) {
            var previous_col = predecessor[cursor];
            assignment[cursor] = assignment[previous_col];
            cursor = previous_col;
          }
          row = row + 1;
        }
        var col_3 = 1;
        var total = 0;
        while (col_3 <= 64) {
          row = assignment[col_3];
          total = total + cost_matrix[row * 65 + col_3];
          col_3 = col_3 + 1;
        }
        digest = mix(digest, total);
        shift_id = shift_id + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
