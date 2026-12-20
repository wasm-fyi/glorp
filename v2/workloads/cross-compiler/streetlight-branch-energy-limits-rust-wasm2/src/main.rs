#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut ELECTRICAL_LOAD: [i32; 128] = [0; 128];
static mut ILLUMINATION: [i32; 128] = [0; 128];
static mut DIMMING: [i32; 128] = [0; 128];

#[inline(never)]
unsafe fn reset_working_set() {
    core::ptr::write_bytes(core::ptr::addr_of_mut!(ELECTRICAL_LOAD).cast::<i32>(), 0, 128);
    core::ptr::write_bytes(core::ptr::addr_of_mut!(DIMMING).cast::<i32>(), 0, 128);
}

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Runs neighborhood streetlight dimming with feeder caps, illumination constraints and temporally smoothed readings.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut city: i32 = 0;
  while city < 26 {
    reset_working_set();
    let mut lamp: i32 = 0;
    let mut step_id: i32 = 0;
    while step_id < 217 {
      lamp = 0;
      while lamp < 128 {
        ILLUMINATION[(lamp) as usize] = 36 + ((((31 * lamp) + (13 * step_id)) + (79 * city)) % 144);
        lamp = lamp + 1;
      }
      let mut feeder: i32 = 0;
      while feeder < 16 {
        let mut consumed: i32 = 0;
        let mut idx: i32 = 0;
        while idx < 8 {
          lamp = (8 * feeder) + idx;
          let mut need: i32 = (ILLUMINATION[(lamp) as usize] + ILLUMINATION[((lamp + 127) % 128) as usize]) / 2;
          if (need < 100 && DIMMING[(lamp) as usize] < 7 && consumed < 182) {
            DIMMING[(lamp) as usize] = DIMMING[(lamp) as usize] + 1;
          } else if ((need > 110 || consumed > 194) && DIMMING[(lamp) as usize] > 0) {
            DIMMING[(lamp) as usize] = DIMMING[(lamp) as usize] - 1;
          }
          let mut power: i32 = 3 + (5 * DIMMING[(lamp) as usize]);
          ELECTRICAL_LOAD[(lamp) as usize] = ((ELECTRICAL_LOAD[(lamp) as usize] * 7) + (power * 16)) / 8;
          consumed = consumed + power;
          idx = idx + 1;
        }
        feeder = feeder + 1;
      }
      step_id = step_id + 1;
    }
    lamp = 0;
    while lamp < 128 {
      digest = mix(digest, ((ELECTRICAL_LOAD[(lamp) as usize] * 9) + DIMMING[(lamp) as usize]));
      lamp = lamp + 1;
    }
    city = city + 1;
  }
  return digest;
}
