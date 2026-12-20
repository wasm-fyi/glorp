module main

__global (
    estimate []int
    target_signal []int
    diagonal []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Solves twenty diagonally dominant calibration systems with fixed-point Gauss-Seidel sweeps and residual checks.
@[export: 'benchmark']
fn benchmark() int {
    if estimate.len == 0 {
        estimate = []int{len: 288, init: 0}
    }
    if target_signal.len == 0 {
        target_signal = []int{len: 288, init: 0}
    }
    if diagonal.len == 0 {
        diagonal = []int{len: 288, init: 0}
    }
  mut digest := 17
  mut sweep_group := 0
  for sweep_group < 20 {
    mut cell := 0
    for cell < 288 {
      target_signal[cell] = 900 + (cell * 193 + (cell / 19) * 37 + sweep_group * 79) % 2800
      diagonal[cell] = 15 + (cell * 11 + sweep_group) % 8
      estimate[cell] = 0
      cell = cell + 1
    }
    mut pass_id := 0
    for pass_id < 40 {
      cell = 0
      for cell < 288 {
        mut residual := 32 * target_signal[cell]
        if cell % 24 > 0 {
          residual = residual + 2 * estimate[cell - 1]
        }
        if cell % 24 < 23 {
          residual = residual + estimate[cell + 1]
        }
        if cell >= 24 {
          residual = residual + 3 * estimate[cell - 24]
        }
        if cell < 264 {
          residual = residual + 2 * estimate[cell + 24]
        }
        mut coefficient := diagonal[cell]
        estimate[cell] = residual / coefficient
        cell = cell + 1
      }
      pass_id = pass_id + 1
    }
    cell = 0
    for cell < 288 {
      mut residual := 32 * target_signal[cell]
      if cell % 24 > 0 {
        residual = residual + 2 * estimate[cell - 1]
      }
      if cell % 24 < 23 {
        residual = residual + estimate[cell + 1]
      }
      if cell >= 24 {
        residual = residual + 3 * estimate[cell - 24]
      }
      if cell < 264 {
        residual = residual + 2 * estimate[cell + 24]
      }
      digest = mix(digest, estimate[cell])
      digest = mix(digest, residual - diagonal[cell] * estimate[cell] + 256)
      cell = cell + 1
    }
    sweep_group = sweep_group + 1
  }
  return digest
}
