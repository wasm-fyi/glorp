using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Applies sparse normal equations with row weights and regularization to successive reconstruction frames.
    private static readonly int[] column_index = new int[5120];
    private static readonly int[] matrix_entry = new int[5120];
    private static readonly int[] row_starts = new int[641];
    private static readonly int[] projection = new int[640];
    private static readonly int[] estimate = new int[512];
    private static readonly int[] gradient = new int[512];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var frame = 0;
      while (frame < 18) {
        var row = 0;
        var used = 0;
        while (row < 640) {
          row_starts[row] = used;
          var count = 2 + (row * 19 + frame * 11) % 7;
          var entry = 0;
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
        var column = 0;
        while (column < 512) {
          estimate[column] = (column * 97 + frame * 19) % 251;
          gradient[column] = 0;
          column = column + 1;
        }
        var iteration = 0;
        while (iteration < 24) {
          row = 0;
          while (row < 640) {
            var entry_2 = row_starts[row];
            var end_row = row_starts[row + 1];
            var s = 0;
            while (entry_2 < end_row) {
              column = column_index[entry_2];
              s = s + matrix_entry[entry_2] * estimate[column];
              entry_2 = entry_2 + 1;
            }
            projection[row] = s * (1 + row % 5);
            row = row + 1;
          }
          row = 0;
          while (row < 640) {
            var entry_3 = row_starts[row];
            var end_row_2 = row_starts[row + 1];
            while (entry_3 < end_row_2) {
              column = column_index[entry_3];
              gradient[column] = gradient[column] + matrix_entry[entry_3] * projection[row];
              entry_3 = entry_3 + 1;
            }
            row = row + 1;
          }
          column = 0;
          while (column < 512) {
            var corrected = gradient[column] + 97 * estimate[column];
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

    public static int Main() => Reconcile();
}
