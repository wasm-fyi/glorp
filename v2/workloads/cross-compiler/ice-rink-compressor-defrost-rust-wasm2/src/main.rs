#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut COOLING: [i32; 32] = [0; 32];
static mut EVAPORATOR: [i32; 32] = [0; 32];
static mut DEFROST: [i32; 32] = [0; 32];

#[inline(never)]
unsafe fn reset_working_set() {
    core::ptr::write_bytes(core::ptr::addr_of_mut!(COOLING).cast::<i32>(), 0, 32);
    core::ptr::write_bytes(core::ptr::addr_of_mut!(DEFROST).cast::<i32>(), 0, 32);
}

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Models refrigeration hysteresis and staggered defrost schedules for a series of rink compressor circuits.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut week: i32 = 0;
  while week < 46 {
    reset_working_set();
    let mut circuit: i32 = 0;
    circuit = 0;
    while circuit < 32 {
      EVAPORATOR[(circuit) as usize] = 190 + (((17 * circuit) + (week * 11)) % 79);
      circuit = circuit + 1;
    }
    let mut clock: i32 = 0;
    while clock < 1320 {
      let mut draw: i32 = 0;
      circuit = 0;
      while circuit < 32 {
        let mut ambient: i32 = 1 + ((((9 * (clock / 11)) + (week * 7)) + circuit) % 7);
        if ((clock + (23 * circuit)) % 137) == 0 {
          DEFROST[(circuit) as usize] = 4 + (circuit % 7);
        }
        if DEFROST[(circuit) as usize] > 0 {
          COOLING[(circuit) as usize] = 0;
          DEFROST[(circuit) as usize] = DEFROST[(circuit) as usize] - 1;
        } else if EVAPORATOR[(circuit) as usize] > (211 + (circuit % 11)) {
          COOLING[(circuit) as usize] = 1;
        } else if EVAPORATOR[(circuit) as usize] < (174 + (circuit % 7)) {
          COOLING[(circuit) as usize] = 0;
        }
        EVAPORATOR[(circuit) as usize] = (EVAPORATOR[(circuit) as usize] + ambient) - (COOLING[(circuit) as usize] * (5 + (circuit % 6)));
        draw = (draw + (COOLING[(circuit) as usize] * (83 + circuit))) + (DEFROST[(circuit) as usize] * 9);
        circuit = circuit + 1;
      }
      if (clock % 13) == 12 {
        digest = mix(digest, draw);
      }
      clock = clock + 1;
    }
    week = week + 1;
  }
  return digest;
}
