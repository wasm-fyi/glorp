#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut MOISTURE: [i32; 128] = [0; 128];
static mut DUTY: [i32; 128] = [0; 128];
static mut FLOW: [i32; 128] = [0; 128];

#[inline(never)]
unsafe fn reset_working_set() {
    core::ptr::write_bytes(core::ptr::addr_of_mut!(DUTY).cast::<i32>(), 0, 128);
    core::ptr::write_bytes(core::ptr::addr_of_mut!(FLOW).cast::<i32>(), 0, 128);
}

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Integrates water usage and threshold driven valve duty in a multi-zone orchard across varying soil retention.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut weather: i32 = 0;
  while weather < 36 {
    reset_working_set();
    let mut sector: i32 = 0;
    sector = 0;
    while sector < 128 {
      MOISTURE[(sector) as usize] = (((19 * sector) + (23 * weather)) % 213) + 310;
      sector = sector + 1;
    }
    let mut tick: i32 = 0;
    while tick < 218 {
      sector = 0;
      while sector < 128 {
        let mut dry: i32 = ((((17 * sector) + (11 * tick)) + (weather * 5)) % 14) + 2;
        let mut rain_amount: i32 = ((7 * tick) + (weather * 19)) % 89;
        if rain_amount < 9 {
          dry = dry - 17;
        }
        if (MOISTURE[(sector) as usize] < 290 && DUTY[(sector) as usize] < 5) {
          DUTY[(sector) as usize] = DUTY[(sector) as usize] + 1;
        } else if (MOISTURE[(sector) as usize] > 431 && DUTY[(sector) as usize] > 0) {
          DUTY[(sector) as usize] = DUTY[(sector) as usize] - 1;
        }
        let mut delivered: i32 = DUTY[(sector) as usize] * (3 + (sector % 4));
        FLOW[(sector) as usize] = FLOW[(sector) as usize] + delivered;
        MOISTURE[(sector) as usize] = (MOISTURE[(sector) as usize] - dry) + delivered;
        sector = sector + 1;
      }
      tick = tick + 1;
    }
    sector = 0;
    while sector < 128 {
      digest = mix(digest, ((MOISTURE[(sector) as usize] + (FLOW[(sector) as usize] * 3)) + DUTY[(sector) as usize]));
      sector = sector + 1;
    }
    weather = weather + 1;
  }
  return digest;
}
