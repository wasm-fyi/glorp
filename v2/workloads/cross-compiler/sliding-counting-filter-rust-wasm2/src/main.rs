#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut RECENT: [i32; 384] = [0; 384];
static mut EXACT: [i32; 4096] = [0; 4096];
static mut HASHED: [i32; 1024] = [0; 1024];

#[inline(never)]
unsafe fn reset_working_set() {
    core::ptr::write_bytes(core::ptr::addr_of_mut!(HASHED).cast::<i32>(), 0, 1024);
}

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Tracks duplicate sensor sessions with three counting-filter projections and an exact active-window audit.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut site: i32 = 0;
  while site < 30 {
    reset_working_set();
    let mut pos: i32 = 1024;
    pos = 0;
    while pos < 4096 {
      EXACT[(pos) as usize] = 0;
      pos = pos + 1;
    }
    let mut packet: i32 = 0;
    let mut predicted: i32 = 0;
    let mut duplicate: i32 = 0;
    let mut false_positive: i32 = 0;
    while packet < 8192 {
      let mut slot: i32 = packet % 384;
      if packet >= 384 {
        let mut previous_id: i32 = RECENT[(slot) as usize];
        let mut a: i32 = (((previous_id * 73) + ((previous_id / 13) * 31)) + (site * 29)) % 1024;
        let mut b: i32 = (((previous_id * 19) + ((previous_id / 31) * 47)) + (site * 17)) % 1024;
        let mut c: i32 = (((previous_id * 47) + ((previous_id / 11) * 73)) + (site * 13)) % 1024;
        HASHED[(a) as usize] = HASHED[(a) as usize] - 1;
        HASHED[(b) as usize] = HASHED[(b) as usize] - 1;
        HASHED[(c) as usize] = HASHED[(c) as usize] - 1;
        EXACT[(previous_id) as usize] = EXACT[(previous_id) as usize] - 1;
      }
      let mut device_id: i32 = (((packet * 193) + ((packet / 17) * 71)) + (site * 83)) % 4096;
      if (((packet * 71) + (site * 29)) % 83) < 34 {
        device_id = (((packet * 53) + ((packet / 23) * 71)) + (site * 17)) % 384;
      }
      let mut a: i32 = (((device_id * 73) + ((device_id / 13) * 31)) + (site * 29)) % 1024;
      let mut b: i32 = (((device_id * 19) + ((device_id / 31) * 47)) + (site * 17)) % 1024;
      let mut c: i32 = (((device_id * 47) + ((device_id / 11) * 73)) + (site * 13)) % 1024;
      if (HASHED[(a) as usize] > 0 && HASHED[(b) as usize] > 0 && HASHED[(c) as usize] > 0) {
        predicted = predicted + 1;
        if EXACT[(device_id) as usize] == 0 {
          false_positive = false_positive + 1;
        }
      }
      if EXACT[(device_id) as usize] > 0 {
        duplicate = duplicate + 1;
      }
      HASHED[(a) as usize] = HASHED[(a) as usize] + 1;
      HASHED[(b) as usize] = HASHED[(b) as usize] + 1;
      HASHED[(c) as usize] = HASHED[(c) as usize] + 1;
      EXACT[(device_id) as usize] = EXACT[(device_id) as usize] + 1;
      RECENT[(slot) as usize] = device_id;
      if (packet % 67) == 0 {
        digest = mix(digest, predicted);
        digest = mix(digest, duplicate);
        digest = mix(digest, false_positive);
      }
      packet = packet + 1;
    }
    digest = mix(digest, predicted);
    digest = mix(digest, duplicate);
    digest = mix(digest, false_positive);
    site = site + 1;
  }
  return digest;
}
