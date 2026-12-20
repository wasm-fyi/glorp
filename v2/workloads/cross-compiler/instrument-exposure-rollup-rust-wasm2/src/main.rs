#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut LUMINANCE: [i32; 20480] = [0; 20480];
static mut USABLE: [i32; 20480] = [0; 20480];
static mut TILE_EXPOSURE: [i32; 80] = [0; 80];
static mut TILE_SATURATION: [i32; 80] = [0; 80];

#[inline(never)]
unsafe fn reset_working_set() {
    core::ptr::write_bytes(core::ptr::addr_of_mut!(TILE_EXPOSURE).cast::<i32>(), 0, 80);
    core::ptr::write_bytes(core::ptr::addr_of_mut!(TILE_SATURATION).cast::<i32>(), 0, 80);
}

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Accumulates optical exposure and saturation counts over masked tiles from a bank of inspection sensors.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut frame: i32 = 0;
  while frame < 18 {
    reset_working_set();
    let mut i: i32 = 0;
    while i < 20480 {
      let mut x: i32 = i % 160;
      let mut y: i32 = i / 160;
      LUMINANCE[(i) as usize] = ((((x * 31) + (y * 19)) + ((x * y) * 13)) + (((x / 17) * frame) * 47)) % 1024;
      let mut mask_value: i32 = 1;
      if ((((x * 11) + (y * 17)) + (frame * 31)) % 73) < 7 {
        mask_value = 0;
      }
      USABLE[(i) as usize] = mask_value;
      i = i + 1;
    }
    i = 0;
    i = 0;
    while i < 20480 {
      let mut x: i32 = i % 160;
      let mut y: i32 = i / 160;
      let mut tile: i32 = (x / 16) + (10 * (y / 16));
      let mut reading: i32 = LUMINANCE[(i) as usize];
      TILE_EXPOSURE[(tile) as usize] = TILE_EXPOSURE[(tile) as usize] + (reading * USABLE[(i) as usize]);
      if (reading >= 984 && USABLE[(i) as usize] > 0) {
        TILE_SATURATION[(tile) as usize] = TILE_SATURATION[(tile) as usize] + 1;
      }
      i = i + 1;
    }
    i = 0;
    while i < 80 {
      digest = mix(digest, TILE_EXPOSURE[(i) as usize]);
      digest = mix(digest, TILE_SATURATION[(i) as usize]);
      i = i + 1;
    }
    frame = frame + 1;
  }
  return digest;
}
