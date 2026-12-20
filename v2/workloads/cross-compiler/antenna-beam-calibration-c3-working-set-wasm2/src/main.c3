module main;
extern fn void glorp_bulk_fill(void* dst, int value, usz len);
extern fn void glorp_bulk_copy(void* dst, void* source, usz len);

int[288] estimate;
int[288] target_signal;
int[288] diagonal;

// Fold benchmark outputs in the same order as the independent model.
fn int mix(int digest, int value) {
  return (digest * 31 + value) % 16777213;
}
// Solves twenty diagonally dominant calibration systems with fixed-point Gauss-Seidel sweeps and residual checks.
fn int benchmark() @export("benchmark") {
  int digest = 17;
  int sweep_group = 0;
  while (sweep_group < 20) {
    glorp_bulk_fill(&estimate[0], 0, (usz)(288 * 4));
    int cell = 0;
    while (cell < 288) {
      target_signal[cell] = 900 + (cell * 193 + (cell / 19) * 37 + sweep_group * 79) % 2800;
      diagonal[cell] = 15 + (cell * 11 + sweep_group) % 8;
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
