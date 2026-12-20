// Fold benchmark outputs in the same order as the independent model.
function mix(digest: i32, value: i32): i32 {
  return (digest * 31 + value) % 16777213;
}

// Solves twenty diagonally dominant calibration systems with fixed-point Gauss-Seidel sweeps and residual checks.
const estimate = new StaticArray<i32>(288);
const target_signal = new StaticArray<i32>(288);
const diagonal = new StaticArray<i32>(288);
export function benchmark(): i32 {
  let digest = 17;
  let sweep_group = 0;
  while (sweep_group < 20) {
    memory.fill(changetype<usize>(estimate), 0, 288 * 4);
    let cell = 0;
    while (cell < 288) {
      target_signal[cell] = 900 + (cell * 193 + (cell / 19) * 37 + sweep_group * 79) % 2800;
      diagonal[cell] = 15 + (cell * 11 + sweep_group) % 8;
      cell = cell + 1;
    }
    let pass_id = 0;
    while (pass_id < 40) {
      cell = 0;
      while (cell < 288) {
        let residual = 32 * target_signal[cell];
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
        let coefficient = diagonal[cell];
        estimate[cell] = residual / coefficient;
        cell = cell + 1;
      }
      pass_id = pass_id + 1;
    }
    cell = 0;
    while (cell < 288) {
      let residual = 32 * target_signal[cell];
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
