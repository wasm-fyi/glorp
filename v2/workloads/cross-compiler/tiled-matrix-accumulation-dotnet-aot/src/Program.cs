using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Multiplies signed sensor calibration matrices in blocked order and folds row totals and extrema.
    private static readonly int[] left_map = new int[3072];
    private static readonly int[] right_map = new int[3072];
    private static readonly int[] product_map = new int[2304];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var run_id = 0;
      while (run_id < 18) {
        var pos = 0;
        while (pos < 3072) {
          var row = pos / 64;
          var col = pos % 64;
          left_map[pos] = (47 * row + 71 * col + (row / 7) * (col / 11) * 31 + run_id * 19) % 117 - 57;
          right_map[pos] = (71 * row + 31 * col + (row / 9) * (col / 7) * 19 + run_id * 31) % 117 - 57;
          pos = pos + 1;
        }
        pos = 0;
        while (pos < 2304) {
          product_map[pos] = 0;
          pos = pos + 1;
        }
        var block_row = 0;
        while (block_row < 48) {
          var block_col = 0;
          while (block_col < 48) {
            var block_inner = 0;
            while (block_inner < 64) {
              var row_2 = block_row;
              while (row_2 < block_row + 8) {
                var col_2 = block_col;
                while (col_2 < block_col + 8) {
                  var value = product_map[row_2 * 48 + col_2];
                  var inner = block_inner;
                  while (inner < block_inner + 8) {
                    value = value + left_map[row_2 * 64 + inner] * right_map[col_2 * 64 + inner];
                    inner = inner + 1;
                  }
                  product_map[row_2 * 48 + col_2] = value;
                  col_2 = col_2 + 1;
                }
                row_2 = row_2 + 1;
              }
              block_inner = block_inner + 8;
            }
            block_col = block_col + 8;
          }
          block_row = block_row + 8;
        }
        var row_3 = 0;
        while (row_3 < 48) {
          var col_3 = 0;
          var largest = 0;
          var accumulated = 0;
          while (col_3 < 48) {
            var value_2 = product_map[row_3 * 48 + col_3];
            accumulated = accumulated + value_2;
            if (value_2 < 0) {
              value_2 = 0 - value_2;
            }
            if (value_2 > largest) {
              largest = value_2;
            }
            col_3 = col_3 + 1;
          }
          digest = mix(digest, largest);
          digest = mix(digest, accumulated + 11000000);
          row_3 = row_3 + 1;
        }
        run_id = run_id + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
