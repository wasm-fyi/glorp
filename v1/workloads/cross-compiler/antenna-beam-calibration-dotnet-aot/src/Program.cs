using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Solves twenty diagonally dominant calibration systems with fixed-point Gauss-Seidel sweeps and residual checks.
    private static readonly int[] estimate = new int[288];
    private static readonly int[] target_signal = new int[288];
    private static readonly int[] diagonal = new int[288];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var sweep_group = 0;
      while (sweep_group < 20) {
        var cell = 0;
        while (cell < 288) {
          target_signal[cell] = 900 + (cell * 193 + (cell / 19) * 37 + sweep_group * 79) % 2800;
          diagonal[cell] = 15 + (cell * 11 + sweep_group) % 8;
          estimate[cell] = 0;
          cell = cell + 1;
        }
        var pass_id = 0;
        while (pass_id < 40) {
          cell = 0;
          while (cell < 288) {
            var residual = 32 * target_signal[cell];
            if (cell % 24 > 0) {
              residual = residual + 2 * estimate[cell - 1];
            }
            if (cell % 24 < 23) {
              residual = residual + estimate[cell + 1];
            }
            if (cell >= 24) {
              residual = residual + 3 * estimate[cell - 24];
            }
            if (cell < 264) {
              residual = residual + 2 * estimate[cell + 24];
            }
            var coefficient = diagonal[cell];
            estimate[cell] = residual / coefficient;
            cell = cell + 1;
          }
          pass_id = pass_id + 1;
        }
        cell = 0;
        while (cell < 288) {
          var residual_2 = 32 * target_signal[cell];
          if (cell % 24 > 0) {
            residual_2 = residual_2 + 2 * estimate[cell - 1];
          }
          if (cell % 24 < 23) {
            residual_2 = residual_2 + estimate[cell + 1];
          }
          if (cell >= 24) {
            residual_2 = residual_2 + 3 * estimate[cell - 24];
          }
          if (cell < 264) {
            residual_2 = residual_2 + 2 * estimate[cell + 24];
          }
          digest = mix(digest, estimate[cell]);
          digest = mix(digest, residual_2 - diagonal[cell] * estimate[cell] + 256);
          cell = cell + 1;
        }
        sweep_group = sweep_group + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
