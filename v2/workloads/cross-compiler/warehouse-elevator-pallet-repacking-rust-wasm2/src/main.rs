#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut MASS: [i32; 90] = [0; 90];
static mut OVERFLOW: [i32; 90] = [0; 90];
static mut TRANSFERRED: [i32; 90] = [0; 90];

#[inline(never)]
unsafe fn reset_working_set() {
    core::ptr::write_bytes(core::ptr::addr_of_mut!(MASS).cast::<i32>(), 0, 90);
    core::ptr::write_bytes(core::ptr::addr_of_mut!(OVERFLOW).cast::<i32>(), 0, 90);
    core::ptr::write_bytes(core::ptr::addr_of_mut!(TRANSFERRED).cast::<i32>(), 0, 90);
}

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Reconciles pallet mass against bay axle limits and moves overflow stock through a neighboring consolidation lane.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut run_id: i32 = 0;
  while run_id < 36 {
    reset_working_set();
    let mut bay: i32 = 0;
    let mut load_id: i32 = 0;
    while load_id < 3810 {
      bay = (((13 * load_id) + (19 * (load_id / 7))) + (23 * run_id)) % 90;
      let mut pieces: i32 = 24 + (((5 * load_id) + (11 * run_id)) % 263);
      let mut left: i32 = pieces;
      let mut routes: i32 = 0;
      while (left > 0 && routes < 4) {
        let mut headroom: i32 = (1078 + (((61 * bay) + (19 * run_id)) % 642)) - MASS[(bay) as usize];
        let mut moved: i32 = left;
        if headroom < moved {
          moved = headroom;
        }
        MASS[(bay) as usize] = MASS[(bay) as usize] + moved;
        TRANSFERRED[(bay) as usize] = TRANSFERRED[(bay) as usize] + (routes * moved);
        left = left - moved;
        bay = (bay + 11) % 90;
        routes = routes + 1;
      }
      OVERFLOW[(bay) as usize] = OVERFLOW[(bay) as usize] + left;
      if (load_id % 7) == 6 {
        let mut served_bay: i32 = ((37 * load_id) + run_id) % 90;
        MASS[(served_bay) as usize] = MASS[(served_bay) as usize] / 4;
      }
      load_id = load_id + 1;
    }
    bay = 0;
    while bay < 90 {
      digest = mix(digest, ((MASS[(bay) as usize] + (5 * OVERFLOW[(bay) as usize])) + TRANSFERRED[(bay) as usize]));
      bay = bay + 1;
    }
    run_id = run_id + 1;
  }
  return digest;
}
