import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Solves twenty diagonally dominant calibration systems with fixed-point Gauss-Seidel sweeps and residual checks.
  private static final int[] estimate = new int[288];
  private static final int[] target_signal = new int[288];
  private static final int[] diagonal = new int[288];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int sweep_group = 0;
    while (sweep_group < 20) {
      int cell = 0;
      while (cell < 288) {
        target_signal[cell] = 900 + (cell * 193 + (cell / 19) * 37 + sweep_group * 79) % 2800;
        diagonal[cell] = 15 + (cell * 11 + sweep_group) % 8;
        estimate[cell] = 0;
        cell = cell + 1;
      }
      int pass_id = 0;
      while (pass_id < 40) {
        cell = 0;
        while (cell < 288) {
          int residual = 32 * target_signal[cell];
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
          int coefficient = diagonal[cell];
          estimate[cell] = residual / coefficient;
          cell = cell + 1;
        }
        pass_id = pass_id + 1;
      }
      cell = 0;
      while (cell < 288) {
        int residual = 32 * target_signal[cell];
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
        digest = mix(digest, estimate[cell]);
        digest = mix(digest, residual - diagonal[cell] * estimate[cell] + 256);
        cell = cell + 1;
      }
      sweep_group = sweep_group + 1;
    }
    return digest;
  }
}
