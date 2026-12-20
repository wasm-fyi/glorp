#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut WINDOW: [i32; 128] = [0; 128];
static mut HISTOGRAM: [i32; 256] = [0; 256];
static mut BUCKETS: [i32; 16] = [0; 16];

#[inline(never)]
unsafe fn reset_working_set() {
    core::ptr::write_bytes(core::ptr::addr_of_mut!(HISTOGRAM).cast::<i32>(), 0, 256);
}

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Repairs short sensor impulses using two-level rolling histograms and median-centered deviation thresholds.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut channel: i32 = 0;
  while channel < 28 {
    reset_working_set();
    let mut value: i32 = 256;
    let mut group: i32 = 0;
    while group < 16 {
      BUCKETS[(group) as usize] = 0;
      group = group + 1;
    }
    let mut sample: i32 = 0;
    let mut corrected: i32 = 0;
    while sample < 4096 {
      let mut center: i32 = 80 + ((((sample / 17) * 19) + (channel * 17)) % 95);
      let mut reading: i32 = (center + (((sample * 97) + (channel * 73)) % 37)) - 18;
      if ((((sample * 53) + (channel * 47)) + ((sample / 13) * 19)) % 83) < 6 {
        reading = ((sample * 97) + (channel * 19)) % 256;
      }
      let mut cursor: i32 = sample % 128;
      let mut count: i32 = sample + 1;
      if sample >= 128 {
        let mut dropped: i32 = WINDOW[(cursor) as usize];
        HISTOGRAM[(dropped) as usize] = HISTOGRAM[(dropped) as usize] - 1;
        group = dropped / 16;
        BUCKETS[(group) as usize] = BUCKETS[(group) as usize] - 1;
        count = 128;
      }
      WINDOW[(cursor) as usize] = reading;
      HISTOGRAM[(reading) as usize] = HISTOGRAM[(reading) as usize] + 1;
      group = reading / 16;
      BUCKETS[(group) as usize] = BUCKETS[(group) as usize] + 1;
      let mut rank: i32 = (count + 1) / 2;
      group = 0;
      while rank > BUCKETS[(group) as usize] {
        rank = rank - BUCKETS[(group) as usize];
        group = group + 1;
      }
      let mut median: i32 = 16 * group;
      while rank > HISTOGRAM[(median) as usize] {
        rank = rank - HISTOGRAM[(median) as usize];
        median = median + 1;
      }
      let mut diff: i32 = reading - median;
      if diff < 0 {
        diff = 0 - diff;
      }
      if diff > (43 + (channel % 11)) {
        corrected = corrected + 1;
        reading = median;
      }
      digest = mix(digest, reading);
      sample = sample + 1;
    }
    digest = mix(digest, corrected);
    channel = channel + 1;
  }
  return digest;
}
