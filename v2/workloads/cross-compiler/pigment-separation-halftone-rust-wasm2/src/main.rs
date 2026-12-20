#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut CURRENT_ERROR: [i32; 100] = [0; 100];
static mut NEXT_ERROR: [i32; 100] = [0; 100];

#[inline(never)]
unsafe fn reset_working_set() {
    core::ptr::write_bytes(core::ptr::addr_of_mut!(CURRENT_ERROR).cast::<i32>(), 0, 100);
}

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Applies serpentine quantization and diffuses neighboring pigment errors across coarse scanned graphics.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut plate: i32 = 0;
  while plate < 16 {
    reset_working_set();
    let mut pad: i32 = 0;
    let mut row: i32 = 0;
    while row < 86 {
      pad = 0;
      while pad < 100 {
        NEXT_ERROR[(pad) as usize] = 0;
        pad = pad + 1;
      }
      let mut x: i32 = 0;
      let mut direction: i32 = 1;
      if (row % 2) == 1 {
        direction = (-1);
      }
      let mut density: i32 = 0;
      while x < 96 {
        let mut col: i32 = x + 2;
        if direction < 0 {
          col = 97 - x;
        }
        let mut target: i32 = 172 + (((((103 * col) + (131 * row)) + (97 * plate)) + (col * row)) % 682);
        let mut corrected: i32 = target + (CURRENT_ERROR[(col) as usize] / 16);
        let mut dot_level: i32 = 0;
        if corrected > 500 {
          dot_level = 1000;
          density = (density + 1) + (col % 7);
        }
        let mut error_value: i32 = corrected - dot_level;
        CURRENT_ERROR[(col + direction) as usize] = CURRENT_ERROR[(col + direction) as usize] + (7 * error_value);
        NEXT_ERROR[(col - direction) as usize] = NEXT_ERROR[(col - direction) as usize] + (3 * error_value);
        NEXT_ERROR[(col) as usize] = NEXT_ERROR[(col) as usize] + (5 * error_value);
        NEXT_ERROR[(col + direction) as usize] = NEXT_ERROR[(col + direction) as usize] + error_value;
        x = x + 1;
      }
      pad = 0;
      while pad < 100 {
        CURRENT_ERROR[(pad) as usize] = NEXT_ERROR[(pad) as usize];
        pad = pad + 1;
      }
      digest = mix(digest, density);
      row = row + 1;
    }
    plate = plate + 1;
  }
  return digest;
}
