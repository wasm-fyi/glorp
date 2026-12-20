#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut PARCEL_KEYS: [i32; 2048] = [0; 2048];
static mut PARCEL_WEIGHTS: [i32; 2048] = [0; 2048];
static mut SORTED_KEYS: [i32; 2048] = [0; 2048];
static mut SORTED_WEIGHTS: [i32; 2048] = [0; 2048];
static mut BUCKETS: [i32; 32] = [0; 32];

#[inline(never)]
unsafe fn reset_working_set() {
    core::ptr::write_bytes(core::ptr::addr_of_mut!(BUCKETS).cast::<i32>(), 0, 32);
}

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Stable radix ordering and parcel weight reconciliation across 24 distribution centers.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut depot: i32 = 0;
  while depot < 24 {
    let mut i: i32 = 0;
    while i < 2048 {
      let mut destination: i32 = (((i * i) + (depot * 13)) + ((i / 19) * 17)) % 113;
      let mut service: i32 = (((i * 13) + (depot * 7)) + (i / 37)) % 6;
      PARCEL_KEYS[(i) as usize] = (128 * service) + destination;
      PARCEL_WEIGHTS[(i) as usize] = ((((i * 31) + ((i / 13) * 17)) + (depot * 13)) % 983) + 17;
      i = i + 1;
    }
    let mut radix: i32 = 1;
    while radix <= 32 {
      reset_working_set();
      let mut bucket: i32 = 32;
      i = 0;
      while i < 2048 {
        let mut pass_key: i32 = PARCEL_KEYS[(i) as usize];
        bucket = (pass_key / radix) % 32;
        BUCKETS[(bucket) as usize] = BUCKETS[(bucket) as usize] + 1;
        i = i + 1;
      }
      bucket = 0;
      let mut offset: i32 = 0;
      while bucket < 32 {
        let mut count: i32 = BUCKETS[(bucket) as usize];
        BUCKETS[(bucket) as usize] = offset;
        offset = offset + count;
        bucket = bucket + 1;
      }
      i = 0;
      while i < 2048 {
        let mut pass_key: i32 = PARCEL_KEYS[(i) as usize];
        bucket = (pass_key / radix) % 32;
        offset = BUCKETS[(bucket) as usize];
        SORTED_KEYS[(offset) as usize] = PARCEL_KEYS[(i) as usize];
        SORTED_WEIGHTS[(offset) as usize] = PARCEL_WEIGHTS[(i) as usize];
        BUCKETS[(bucket) as usize] = offset + 1;
        i = i + 1;
      }
      i = 0;
      while i < 2048 {
        PARCEL_KEYS[(i) as usize] = SORTED_KEYS[(i) as usize];
        PARCEL_WEIGHTS[(i) as usize] = SORTED_WEIGHTS[(i) as usize];
        i = i + 1;
      }
      radix = radix * 32;
    }
    let mut weight: i32 = 0;
    let mut prev: i32 = PARCEL_KEYS[(0) as usize];
    i = 0;
    while i < 2048 {
      let mut key: i32 = PARCEL_KEYS[(i) as usize];
      if key != prev {
        digest = mix(digest, prev);
        digest = mix(digest, weight);
        weight = 0;
        prev = key;
      }
      weight = weight + PARCEL_WEIGHTS[(i) as usize];
      digest = mix(digest, PARCEL_WEIGHTS[(i) as usize]);
      i = i + 1;
    }
    digest = mix(digest, prev);
    digest = mix(digest, weight);
    depot = depot + 1;
  }
  return digest;
}
