#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut LEFT_MAP: [i32; 3072] = [0; 3072];
static mut RIGHT_MAP: [i32; 3072] = [0; 3072];
static mut PRODUCT_MAP: [i32; 2304] = [0; 2304];

#[inline(never)]
unsafe fn reset_working_set() {
    core::ptr::write_bytes(core::ptr::addr_of_mut!(PRODUCT_MAP).cast::<i32>(), 0, 2304);
}

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Multiplies signed sensor calibration matrices in blocked order and folds row totals and extrema.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut run_id: i32 = 0;
  while run_id < 18 {
    let mut pos: i32 = 0;
    while pos < 3072 {
      let mut row: i32 = pos / 64;
      let mut col: i32 = pos % 64;
      LEFT_MAP[(pos) as usize] = (((((47 * row) + (71 * col)) + (((row / 7) * (col / 11)) * 31)) + (run_id * 19)) % 117) - 57;
      RIGHT_MAP[(pos) as usize] = (((((71 * row) + (31 * col)) + (((row / 9) * (col / 7)) * 19)) + (run_id * 31)) % 117) - 57;
      pos = pos + 1;
    }
    reset_working_set();
    pos = 2304;
    let mut block_row: i32 = 0;
    while block_row < 48 {
      let mut block_col: i32 = 0;
      while block_col < 48 {
        let mut block_inner: i32 = 0;
        while block_inner < 64 {
          let mut row: i32 = block_row;
          while row < (block_row + 8) {
            let mut col: i32 = block_col;
            while col < (block_col + 8) {
              let mut value: i32 = PRODUCT_MAP[((row * 48) + col) as usize];
              let mut inner: i32 = block_inner;
              while inner < (block_inner + 8) {
                value = value + (LEFT_MAP[((row * 64) + inner) as usize] * RIGHT_MAP[((col * 64) + inner) as usize]);
                inner = inner + 1;
              }
              PRODUCT_MAP[((row * 48) + col) as usize] = value;
              col = col + 1;
            }
            row = row + 1;
          }
          block_inner = block_inner + 8;
        }
        block_col = block_col + 8;
      }
      block_row = block_row + 8;
    }
    let mut row: i32 = 0;
    while row < 48 {
      let mut col: i32 = 0;
      let mut largest: i32 = 0;
      let mut accumulated: i32 = 0;
      while col < 48 {
        let mut value: i32 = PRODUCT_MAP[((row * 48) + col) as usize];
        accumulated = accumulated + value;
        if value < 0 {
          value = 0 - value;
        }
        if value > largest {
          largest = value;
        }
        col = col + 1;
      }
      digest = mix(digest, largest);
      digest = mix(digest, (accumulated + 11000000));
      row = row + 1;
    }
    run_id = run_id + 1;
  }
  return digest;
}
