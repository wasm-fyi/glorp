#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut DISTRICT_ENERGY: [i32; 72] = [0; 72];
static mut DISTRICT_REVENUE: [i32; 72] = [0; 72];
static mut SERVICE_CLASS: [i32; 72] = [0; 72];

#[inline(never)]
unsafe fn reset_working_set() {
    core::ptr::write_bytes(core::ptr::addr_of_mut!(DISTRICT_ENERGY).cast::<i32>(), 0, 72);
    core::ptr::write_bytes(core::ptr::addr_of_mut!(DISTRICT_REVENUE).cast::<i32>(), 0, 72);
    core::ptr::write_bytes(core::ptr::addr_of_mut!(SERVICE_CLASS).cast::<i32>(), 0, 72);
}

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Reduces metered charging sessions into district tariff ledgers and reports interval deltas.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut billing_day: i32 = 0;
  while billing_day < 24 {
    reset_working_set();
    let mut district: i32 = 0;
    let mut session: i32 = 0;
    while session < 4096 {
      district = (((session * 97) + ((session / 19) * 43)) + (billing_day * 31)) % 72;
      let mut delivered: i32 = 40 + ((((session * 97) + ((session / 7) * 137)) + (billing_day * 41)) % 931);
      let mut hour: i32 = ((session * 19) + (billing_day * 17)) % 24;
      let mut tariff: i32 = 17 + (district % 9);
      if (hour >= 16 && hour < 21) {
        tariff = tariff + 11;
      }
      if ((session + (billing_day * 7)) % 37) == 0 {
        DISTRICT_REVENUE[(district) as usize] = DISTRICT_REVENUE[(district) as usize] - (delivered * tariff);
        DISTRICT_ENERGY[(district) as usize] = DISTRICT_ENERGY[(district) as usize] - delivered;
      } else {
        DISTRICT_REVENUE[(district) as usize] = DISTRICT_REVENUE[(district) as usize] + (delivered * tariff);
        DISTRICT_ENERGY[(district) as usize] = DISTRICT_ENERGY[(district) as usize] + delivered;
        SERVICE_CLASS[(district) as usize] = SERVICE_CLASS[(district) as usize] + 1;
      }
      session = session + 1;
    }
    district = 0;
    while district < 72 {
      digest = mix(digest, (DISTRICT_ENERGY[(district) as usize] + 1000000));
      digest = mix(digest, (DISTRICT_REVENUE[(district) as usize] + 3000000));
      digest = mix(digest, SERVICE_CLASS[(district) as usize]);
      district = district + 1;
    }
    billing_day = billing_day + 1;
  }
  return digest;
}
