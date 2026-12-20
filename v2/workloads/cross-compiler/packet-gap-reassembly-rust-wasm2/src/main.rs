#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut RECEIVED: [i32; 4096] = [0; 4096];
static mut PAYLOAD_BYTES: [i32; 4096] = [0; 4096];
static mut BURST_ORDER: [i32; 256] = [0; 256];

#[inline(never)]
unsafe fn reset_working_set() {
    core::ptr::write_bytes(core::ptr::addr_of_mut!(RECEIVED).cast::<i32>(), 0, 4096);
    core::ptr::write_bytes(core::ptr::addr_of_mut!(PAYLOAD_BYTES).cast::<i32>(), 0, 4096);
}

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Reassembles overlapping out-of-order byte ranges with contiguous delivery and duplicate tracking.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut stream_id: i32 = 0;
  while stream_id < 32 {
    reset_working_set();
    let mut pos: i32 = 4096;
    let mut item: i32 = 0;
    while item < 256 {
      BURST_ORDER[(item) as usize] = ((73 * item) + (stream_id * 31)) % 256;
      item = item + 1;
    }
    item = 0;
    let mut delivered: i32 = 0;
    let mut duplicates: i32 = 0;
    while item < 256 {
      let mut fragment: i32 = BURST_ORDER[(item) as usize];
      let mut base: i32 = fragment * 16;
      let mut size: i32 = 16 + (((fragment * 17) + (stream_id * 13)) % 27);
      if (base + size) > 4096 {
        size = 4096 - base;
      }
      let mut local_pos: i32 = 0;
      while local_pos < size {
        pos = base + local_pos;
        if RECEIVED[(pos) as usize] == 1 {
          duplicates = duplicates + 1;
        } else {
          RECEIVED[(pos) as usize] = 1;
          PAYLOAD_BYTES[(pos) as usize] = (((pos * 193) + ((pos / 19) * 173)) + (stream_id * 13)) % 251;
        }
        local_pos = local_pos + 1;
      }
      let mut open_stream: i32 = 1;
      let mut flushed: i32 = 0;
      while (delivered < 4096 && open_stream > 0) {
        if RECEIVED[(delivered) as usize] == 1 {
          digest = mix(digest, PAYLOAD_BYTES[(delivered) as usize]);
          delivered = delivered + 1;
          flushed = flushed + 1;
        } else {
          open_stream = 0;
        }
      }
      digest = mix(digest, flushed);
      item = item + 1;
    }
    digest = mix(digest, delivered);
    digest = mix(digest, duplicates);
    stream_id = stream_id + 1;
  }
  return digest;
}
