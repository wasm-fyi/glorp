#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut LAST_TIME: [i32; 1536] = [0; 1536];
static mut LAST_ZONE: [i32; 1536] = [0; 1536];
static mut PAID_TODAY: [i32; 1536] = [0; 1536];
static mut DAY_OF_CARD: [i32; 1536] = [0; 1536];
static mut OPERATOR_MONEY: [i32; 12] = [0; 12];

#[inline(never)]
unsafe fn reset_working_set() {
    core::ptr::write_bytes(core::ptr::addr_of_mut!(OPERATOR_MONEY).cast::<i32>(), 0, 12);
}

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Clears dated transit fare events with transfer windows, zone upgrades, daily caps, and operator settlement.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut trace: i32 = 0;
  while trace < 20 {
    let mut card: i32 = 0;
    while card < 1536 {
      DAY_OF_CARD[(card) as usize] = (-1);
      LAST_TIME[(card) as usize] = (-720);
      LAST_ZONE[(card) as usize] = 0;
      PAID_TODAY[(card) as usize] = 0;
      card = card + 1;
    }
    let mut day: i32 = 0;
    while day < 21 {
      reset_working_set();
      let mut operator: i32 = 0;
      while operator < 12 {
        operator = operator + 1;
      }
      let mut event: i32 = 0;
      let mut waived: i32 = 0;
      while event < 6144 {
        let mut minute: i32 = (event * 15) / 64;
        let mut timepoint: i32 = (day * 1440) + minute;
        let mut region: i32 = (((trace * 29) + (day * 7)) + (event / 96)) % 37;
        card = (((event * 109) + ((event / 13) * 37)) + (region * 41)) % 1536;
        operator = (((card * 19) + (event / 7)) + trace) % 12;
        let mut zone: i32 = (((event / 17) + (operator * 3)) + (day * 5)) % 8;
        let mut baseline: i32 = (140 + (53 * zone)) + (7 * (operator % 3));
        let mut cap: i32 = 850 + (45 * (card % 5));
        if (card % 11) < 4 {
          baseline = (baseline * 2) / 3;
          cap = (cap * 2) / 3;
        }
        if DAY_OF_CARD[(card) as usize] != day {
          DAY_OF_CARD[(card) as usize] = day;
          PAID_TODAY[(card) as usize] = 0;
        }
        let mut fare: i32 = baseline;
        if (timepoint - LAST_TIME[(card) as usize]) <= 87 {
          let mut upgrade: i32 = zone - LAST_ZONE[(card) as usize];
          fare = 0;
          if upgrade > 0 {
            fare = 53 * upgrade;
          }
          if fare > baseline {
            fare = baseline;
          }
        }
        if (PAID_TODAY[(card) as usize] + fare) > cap {
          fare = cap - PAID_TODAY[(card) as usize];
        }
        waived = (waived + baseline) - fare;
        OPERATOR_MONEY[(operator) as usize] = OPERATOR_MONEY[(operator) as usize] + fare;
        PAID_TODAY[(card) as usize] = PAID_TODAY[(card) as usize] + fare;
        LAST_TIME[(card) as usize] = timepoint;
        LAST_ZONE[(card) as usize] = zone;
        event = event + 1;
      }
      digest = mix(digest, waived);
      operator = 0;
      while operator < 12 {
        digest = mix(digest, OPERATOR_MONEY[(operator) as usize]);
        operator = operator + 1;
      }
      day = day + 1;
    }
    trace = trace + 1;
  }
  return digest;
}
