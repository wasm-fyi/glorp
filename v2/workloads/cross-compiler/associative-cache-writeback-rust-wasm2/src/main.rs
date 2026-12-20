#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut TAGS: [i32; 256] = [0; 256];
static mut DIRTY: [i32; 256] = [0; 256];
static mut AGES: [i32; 64] = [0; 64];

#[inline(never)]
unsafe fn reset_working_set() {
    core::ptr::write_bytes(core::ptr::addr_of_mut!(AGES).cast::<i32>(), 0, 64);
}

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Replays tiled memory traffic through a four-way write-back cache with per-set tree pseudo-LRU.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut trace_id: i32 = 0;
  while trace_id < 32 {
    let mut line: i32 = 0;
    while line < 256 {
      TAGS[(line) as usize] = (-1);
      DIRTY[(line) as usize] = 0;
      line = line + 1;
    }
    reset_working_set();
    let mut set_id: i32 = 64;
    let mut misses: i32 = 0;
    let mut flushes: i32 = 0;
    let mut request: i32 = 0;
    while request < 12288 {
      let mut row: i32 = request / 192;
      let mut col: i32 = request % 192;
      let mut address: i32 = ((((row % 12) * 193) + ((col / 24) * 31)) + (trace_id * 17)) * 64;
      if (col % 7) < 3 {
        address = ((((row * 97) + (col * 83)) + (trace_id * 61)) % 4096) * 64;
      }
      let mut block: i32 = address / 64;
      set_id = block % 64;
      let mut tag: i32 = block / 64;
      let mut based: i32 = 4 * set_id;
      let mut selected: i32 = 4;
      let mut way: i32 = 0;
      while way < 4 {
        if TAGS[(based + way) as usize] == tag {
          selected = way;
        }
        way = way + 1;
      }
      let mut state: i32 = AGES[(set_id) as usize];
      let mut root_bit: i32 = state % 2;
      let mut left_bit: i32 = (state / 2) % 2;
      let mut right_bit: i32 = state / 4;
      if selected == 4 {
        misses = misses + 1;
        selected = left_bit;
        if root_bit == 1 {
          selected = 2 + right_bit;
        }
        way = 4;
        while way > 0 {
          way = way - 1;
          if TAGS[(based + way) as usize] < 0 {
            selected = way;
          }
        }
        line = based + selected;
        flushes = flushes + DIRTY[(line) as usize];
        TAGS[(line) as usize] = tag;
        DIRTY[(line) as usize] = 0;
      }
      line = based + selected;
      if (((row + (3 * col)) + trace_id) % 13) < 4 {
        DIRTY[(line) as usize] = 1;
      }
      if selected < 2 {
        root_bit = 1;
        left_bit = 1 - selected;
      } else {
        root_bit = 0;
        right_bit = 3 - selected;
      }
      AGES[(set_id) as usize] = (root_bit + (2 * left_bit)) + (4 * right_bit);
      if (request % 199) == 0 {
        digest = mix(digest, misses);
        digest = mix(digest, flushes);
      }
      request = request + 1;
    }
    digest = mix(digest, misses);
    digest = mix(digest, flushes);
    trace_id = trace_id + 1;
  }
  return digest;
}
