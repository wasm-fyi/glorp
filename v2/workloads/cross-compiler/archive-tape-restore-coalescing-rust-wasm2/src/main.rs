#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut BUCKET_HEAD: [i32; 96] = [0; 96];
static mut CHAIN_NEXT: [i32; 5120] = [0; 5120];
static mut EXTENT_START: [i32; 5120] = [0; 5120];
static mut EXTENT_BLOCKS: [i32; 5120] = [0; 5120];

#[inline(never)]
unsafe fn reset_working_set() {
    core::ptr::write_bytes(core::ptr::addr_of_mut!(BUCKET_HEAD).cast::<i32>(), 0, 96);
}

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Buckets archived file extents by tape and wraps contiguous requests into bounded restore reads.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut manifest: i32 = 0;
  while manifest < 24 {
    reset_working_set();
    let mut tape: i32 = 0;
    let mut request: i32 = 0;
    while request < 5120 {
      tape = (((request * 17) + ((request / 73) * 29)) + (manifest * 13)) % 96;
      EXTENT_START[(request) as usize] = (((request * 31) + ((request / 5) * 17)) + (manifest * 47)) % 8200;
      EXTENT_BLOCKS[(request) as usize] = 1 + (((request * 13) + (manifest * 11)) % 192);
      CHAIN_NEXT[(request) as usize] = BUCKET_HEAD[(tape) as usize];
      BUCKET_HEAD[(tape) as usize] = request + 1;
      request = request + 1;
    }
    tape = 0;
    while tape < 96 {
      let mut pending: i32 = BUCKET_HEAD[(tape) as usize];
      let mut sorted: i32 = 0;
      while pending > 0 {
        request = pending - 1;
        pending = CHAIN_NEXT[(request) as usize];
        let mut previous: i32 = 0;
        let mut cursor: i32 = sorted;
        let mut insert: i32 = 1;
        while (cursor > 0 && insert > 0) {
          if EXTENT_START[(cursor - 1) as usize] > EXTENT_START[(request) as usize] {
            insert = 0;
          } else {
            previous = cursor;
            cursor = CHAIN_NEXT[(cursor - 1) as usize];
          }
        }
        CHAIN_NEXT[(request) as usize] = cursor;
        if previous == 0 {
          sorted = request + 1;
        } else {
          CHAIN_NEXT[(previous - 1) as usize] = request + 1;
        }
      }
      let mut seek: i32 = 0;
      let mut blocks: i32 = 0;
      let mut reads: i32 = 0;
      let mut left: i32 = 0;
      let mut right: i32 = 0;
      let mut cursor: i32 = sorted;
      while cursor > 0 {
        let mut start: i32 = EXTENT_START[(cursor - 1) as usize];
        let mut end: i32 = start + EXTENT_BLOCKS[(cursor - 1) as usize];
        if (reads == 0 || start > (right + 31) || (end - left) > 528) {
          if reads > 0 {
            blocks = (blocks + right) - left;
          }
          if start > right {
            seek = (seek + start) - right;
          }
          left = start;
          right = end;
          reads = reads + 1;
        } else if end > right {
          right = end;
        }
        cursor = CHAIN_NEXT[(cursor - 1) as usize];
      }
      if reads > 0 {
        blocks = (blocks + right) - left;
      }
      digest = mix(digest, seek);
      digest = mix(digest, blocks);
      digest = mix(digest, reads);
      tape = tape + 1;
    }
    manifest = manifest + 1;
  }
  return digest;
}
