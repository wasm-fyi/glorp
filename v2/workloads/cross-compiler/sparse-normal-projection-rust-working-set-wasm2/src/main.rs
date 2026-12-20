#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut COLUMN_INDEX: [i32; 5120] = [0; 5120];
static mut MATRIX_ENTRY: [i32; 5120] = [0; 5120];
static mut ROW_STARTS: [i32; 641] = [0; 641];
static mut PROJECTION: [i32; 640] = [0; 640];
static mut ESTIMATE: [i32; 512] = [0; 512];
static mut GRADIENT: [i32; 512] = [0; 512];

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Applies sparse normal equations with row weights and regularization to successive reconstruction frames.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut frame: i32 = 0;
  while frame < 18 {
    let mut row: i32 = 0;
    let mut used: i32 = 0;
    while row < 640 {
      ROW_STARTS[(row) as usize] = used;
      let mut count: i32 = 2 + (((row * 19) + (frame * 11)) % 7);
      let mut entry: i32 = 0;
      while entry < count {
        COLUMN_INDEX[(used) as usize] = (((row * 17) + ((entry * entry) * 23)) + (frame * 7)) % 512;
        MATRIX_ENTRY[(used) as usize] = 1 + ((((row * 13) + (entry * 29)) + frame) % 11);
        used = used + 1;
        entry = entry + 1;
      }
      PROJECTION[(row) as usize] = 0;
      row = row + 1;
    }
    ROW_STARTS[(640) as usize] = used;
    core::ptr::write_bytes((&raw mut GRADIENT).cast::<u8>(), 0, (512 * 4) as usize);
    let mut column: i32 = 0;
    while column < 512 {
      ESTIMATE[(column) as usize] = ((column * 97) + (frame * 19)) % 251;
      column = column + 1;
    }
    let mut iteration: i32 = 0;
    while iteration < 24 {
      row = 0;
      while row < 640 {
        let mut entry: i32 = ROW_STARTS[(row) as usize];
        let mut end_row: i32 = ROW_STARTS[(row + 1) as usize];
        let mut s: i32 = 0;
        while entry < end_row {
          column = COLUMN_INDEX[(entry) as usize];
          s = s + (MATRIX_ENTRY[(entry) as usize] * ESTIMATE[(column) as usize]);
          entry = entry + 1;
        }
        PROJECTION[(row) as usize] = s * (1 + (row % 5));
        row = row + 1;
      }
      row = 0;
      while row < 640 {
        let mut entry: i32 = ROW_STARTS[(row) as usize];
        let mut end_row: i32 = ROW_STARTS[(row + 1) as usize];
        while entry < end_row {
          column = COLUMN_INDEX[(entry) as usize];
          GRADIENT[(column) as usize] = GRADIENT[(column) as usize] + (MATRIX_ENTRY[(entry) as usize] * PROJECTION[(row) as usize]);
          entry = entry + 1;
        }
        row = row + 1;
      }
      column = 0;
      while column < 512 {
        let mut corrected: i32 = GRADIENT[(column) as usize] + (97 * ESTIMATE[(column) as usize]);
        ESTIMATE[(column) as usize] = ((corrected / 37) + (column * 17)) % 251;
        GRADIENT[(column) as usize] = 0;
        column = column + 1;
      }
      iteration = iteration + 1;
    }
    column = 0;
    while column < 512 {
      digest = mix(digest, ESTIMATE[(column) as usize]);
      column = column + 1;
    }
    row = 0;
    while row < 640 {
      digest = mix(digest, PROJECTION[(row) as usize]);
      row = row + 1;
    }
    frame = frame + 1;
  }
  return digest;
}
