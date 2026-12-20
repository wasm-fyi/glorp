#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut TIMESTAMPS: [i32; 3072] = [0; 3072];
static mut CODES: [i32; 3072] = [0; 3072];
static mut AMOUNTS: [i32; 3072] = [0; 3072];
static mut ACTIVE: [i32; 96] = [0; 96];
static mut TOTAL_VALUE: [i32; 96] = [0; 96];

#[inline(never)]
unsafe fn reset_working_set() {
    core::ptr::write_bytes(core::ptr::addr_of_mut!(ACTIVE).cast::<i32>(), 0, 96);
    core::ptr::write_bytes(core::ptr::addr_of_mut!(TOTAL_VALUE).cast::<i32>(), 0, 96);
}

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Joins observations across timestamp streams with a sliding keyed window and independent value sums.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut scenario: i32 = 0;
  while scenario < 35 {
    reset_working_set();
    let mut key: i32 = 96;
    let mut sensor_time: i32 = 0;
    let mut item: i32 = 0;
    while item < 3072 {
      sensor_time = sensor_time + ((((item * 17) + (scenario * 23)) + ((item / 19) * 31)) % 9);
      TIMESTAMPS[(item) as usize] = sensor_time;
      CODES[(item) as usize] = (((item * 119) + (scenario * 61)) + ((item / 13) * 31)) % 96;
      AMOUNTS[(item) as usize] = 2 + (((item * 97) + (scenario * 23)) % 193);
      item = item + 1;
    }
    let mut lower: i32 = 0;
    let mut upper: i32 = 0;
    let mut query_time: i32 = 0;
    let mut query_id: i32 = 0;
    while query_id < 2048 {
      query_time = query_time + ((((query_id * 29) + (scenario * 47)) + ((query_id / 17) * 13)) % 13);
      let mut until: i32 = query_time + 15;
      let mut after: i32 = query_time - 35;
      let mut adding: i32 = 1;
      while (upper < 3072 && adding > 0) {
        if TIMESTAMPS[(upper) as usize] <= until {
          key = CODES[(upper) as usize];
          ACTIVE[(key) as usize] = ACTIVE[(key) as usize] + 1;
          TOTAL_VALUE[(key) as usize] = TOTAL_VALUE[(key) as usize] + AMOUNTS[(upper) as usize];
          upper = upper + 1;
        } else {
          adding = 0;
        }
      }
      let mut removing: i32 = 1;
      while (lower < upper && removing > 0) {
        if TIMESTAMPS[(lower) as usize] < after {
          key = CODES[(lower) as usize];
          ACTIVE[(key) as usize] = ACTIVE[(key) as usize] - 1;
          TOTAL_VALUE[(key) as usize] = TOTAL_VALUE[(key) as usize] - AMOUNTS[(lower) as usize];
          lower = lower + 1;
        } else {
          removing = 0;
        }
      }
      key = (((query_id * 71) + ((query_id / 9) * 41)) + (scenario * 131)) % 96;
      digest = mix(digest, ACTIVE[(key) as usize]);
      digest = mix(digest, TOTAL_VALUE[(key) as usize]);
      query_id = query_id + 1;
    }
    scenario = scenario + 1;
  }
  return digest;
}
