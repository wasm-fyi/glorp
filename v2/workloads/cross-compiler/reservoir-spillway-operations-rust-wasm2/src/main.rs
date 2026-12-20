#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut POOL: [i32; 48] = [0; 48];
static mut PREVIOUS_RELEASE: [i32; 48] = [0; 48];
static mut CAPACITY: [i32; 48] = [0; 48];
static mut IRRIGATION_SHORTFALL: [i32; 48] = [0; 48];

#[inline(never)]
unsafe fn reset_working_set() {
    core::ptr::write_bytes(core::ptr::addr_of_mut!(IRRIGATION_SHORTFALL).cast::<i32>(), 0, 48);
}

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Simulates daily river-cascade dispatch under turbine ramp limits, spill events, and minimum downstream flow.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut basin: i32 = 0;
  while basin < 24 {
    reset_working_set();
    let mut station: i32 = 0;
    while station < 48 {
      CAPACITY[(station) as usize] = 11000 + (((station * 1717) + (basin * 1277)) % 27001);
      POOL[(station) as usize] = (CAPACITY[(station) as usize] * 2) / 3;
      PREVIOUS_RELEASE[(station) as usize] = 0;
      station = station + 1;
    }
    let mut day: i32 = 0;
    while day < 365 {
      let mut upstream: i32 = 0;
      let mut storm_cycle: i32 = (((day * 13) + (day / 17)) + (basin * 31)) % 97;
      let mut energy: i32 = 0;
      let mut overflow: i32 = 0;
      station = 0;
      while station < 48 {
        let mut inflow: i32 = (((day * 151) + (station * 83)) + (basin * 47)) % 989;
        if (storm_cycle > 78 && (((station * 19) + (day * 7)) % 39) < 23) {
          inflow = (inflow + 1017) + (storm_cycle * 43);
        }
        let mut demand: i32 = 850 + ((((station * 59) + (basin * 173)) + (day * 23)) % 2400);
        let mut stored: i32 = (POOL[(station) as usize] + upstream) + inflow;
        let mut reserve: i32 = CAPACITY[(station) as usize] / 7;
        let mut target: i32 = ((stored - reserve) / 6) + ((station % 11) * 73);
        let mut release: i32 = target;
        let mut ramp: i32 = 230 + (((station * 17) + (basin * 7)) % 200);
        if release > (PREVIOUS_RELEASE[(station) as usize] + ramp) {
          release = PREVIOUS_RELEASE[(station) as usize] + ramp;
        }
        if release < (PREVIOUS_RELEASE[(station) as usize] - ramp) {
          release = PREVIOUS_RELEASE[(station) as usize] - ramp;
        }
        if release < 0 {
          release = 0;
        }
        if release > stored {
          release = stored;
        }
        if release > 3460 {
          release = 3460;
        }
        let mut remaining: i32 = stored - release;
        let mut spill: i32 = 0;
        if remaining > CAPACITY[(station) as usize] {
          spill = remaining - CAPACITY[(station) as usize];
          remaining = CAPACITY[(station) as usize];
        }
        let mut supply: i32 = release + spill;
        if supply < demand {
          IRRIGATION_SHORTFALL[(station) as usize] = (IRRIGATION_SHORTFALL[(station) as usize] + demand) - supply;
        }
        let mut allocation: i32 = demand;
        if allocation > (supply / 3) {
          allocation = supply / 3;
        }
        upstream = supply - allocation;
        energy = energy + (release * (12 + (remaining / 1024)));
        overflow = overflow + spill;
        POOL[(station) as usize] = remaining;
        PREVIOUS_RELEASE[(station) as usize] = release;
        station = station + 1;
      }
      digest = mix(digest, energy);
      digest = mix(digest, overflow);
      day = day + 1;
    }
    station = 0;
    while station < 48 {
      digest = mix(digest, POOL[(station) as usize]);
      digest = mix(digest, IRRIGATION_SHORTFALL[(station) as usize]);
      station = station + 1;
    }
    basin = basin + 1;
  }
  return digest;
}
