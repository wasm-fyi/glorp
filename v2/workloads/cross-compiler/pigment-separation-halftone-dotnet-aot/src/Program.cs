using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Applies serpentine quantization and diffuses neighboring pigment errors across coarse scanned graphics.
    private static readonly int[] current_error = new int[100];
    private static readonly int[] next_error = new int[100];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var plate = 0;
      while (plate < 16) {
        var pad = 0;
        while (pad < 100) {
          current_error[pad] = 0;
          pad = pad + 1;
        }
        var row = 0;
        while (row < 86) {
          pad = 0;
          while (pad < 100) {
            next_error[pad] = 0;
            pad = pad + 1;
          }
          var x = 0;
          var direction = 1;
          if (row % 2 == 1) {
            direction = -1;
          }
          var density = 0;
          while (x < 96) {
            var col = x + 2;
            if (direction < 0) {
              col = 97 - x;
            }
            var target = 172 + (103 * col + 131 * row + 97 * plate + col * row) % 682;
            var corrected = target + current_error[col] / 16;
            var dot_level = 0;
            if (corrected > 500) {
              dot_level = 1000;
              density = density + 1 + col % 7;
            }
            var error_value = corrected - dot_level;
            current_error[col + direction] = current_error[col + direction] + 7 * error_value;
            next_error[col - direction] = next_error[col - direction] + 3 * error_value;
            next_error[col] = next_error[col] + 5 * error_value;
            next_error[col + direction] = next_error[col + direction] + error_value;
            x = x + 1;
          }
          pad = 0;
          while (pad < 100) {
            current_error[pad] = next_error[pad];
            pad = pad + 1;
          }
          digest = mix(digest, density);
          row = row + 1;
        }
        plate = plate + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
