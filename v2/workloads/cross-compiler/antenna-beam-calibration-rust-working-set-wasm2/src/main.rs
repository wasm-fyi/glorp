#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut ESTIMATE: [i32; 288] = [0; 288];
static mut TARGET_SIGNAL: [i32; 288] = [0; 288];
static mut DIAGONAL: [i32; 288] = [0; 288];

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Solves twenty diagonally dominant calibration systems with fixed-point Gauss-Seidel sweeps and residual checks.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut sweep_group: i32 = 0;
  while sweep_group < 20 {
    core::ptr::write_bytes((&raw mut ESTIMATE).cast::<u8>(), 0, (288 * 4) as usize);
    let mut cell: i32 = 0;
    while cell < 288 {
      TARGET_SIGNAL[(cell) as usize] = 900 + ((((cell * 193) + ((cell / 19) * 37)) + (sweep_group * 79)) % 2800);
      DIAGONAL[(cell) as usize] = 15 + (((cell * 11) + sweep_group) % 8);
      cell = cell + 1;
    }
    let mut pass_id: i32 = 0;
    while pass_id < 40 {
      cell = 0;
      while cell < 288 {
        let mut residual: i32 = 32 * TARGET_SIGNAL[(cell) as usize];
        if (cell % 24) > 0 {
          residual = residual + (2 * ESTIMATE[(cell - 1) as usize]);
        }
        if (cell % 24) < 23 {
          residual = residual + ESTIMATE[(cell + 1) as usize];
        }
        if cell >= 24 {
          residual = residual + (3 * ESTIMATE[(cell - 24) as usize]);
        }
        if cell < 264 {
          residual = residual + (2 * ESTIMATE[(cell + 24) as usize]);
        }
        let mut coefficient: i32 = DIAGONAL[(cell) as usize];
        ESTIMATE[(cell) as usize] = residual / coefficient;
        cell = cell + 1;
      }
      pass_id = pass_id + 1;
    }
    cell = 0;
    while cell < 288 {
      let mut residual: i32 = 32 * TARGET_SIGNAL[(cell) as usize];
      if (cell % 24) > 0 {
        residual = residual + (2 * ESTIMATE[(cell - 1) as usize]);
      }
      if (cell % 24) < 23 {
        residual = residual + ESTIMATE[(cell + 1) as usize];
      }
      if cell >= 24 {
        residual = residual + (3 * ESTIMATE[(cell - 24) as usize]);
      }
      if cell < 264 {
        residual = residual + (2 * ESTIMATE[(cell + 24) as usize]);
      }
      digest = mix(digest, ESTIMATE[(cell) as usize]);
      digest = mix(digest, ((residual - (DIAGONAL[(cell) as usize] * ESTIMATE[(cell) as usize])) + 256));
      cell = cell + 1;
    }
    sweep_group = sweep_group + 1;
  }
  return digest;
}
