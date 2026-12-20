#![no_std]
#![allow(unused_mut, unused_parens)]

extern "C" {
    fn glorp_abort() -> !;
}

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    unsafe { glorp_abort() }
}

static mut BASE_MAP: [i32; 3072] = [0; 3072];
static mut HORIZONTAL: [i32; 3072] = [0; 3072];
static mut RESULT_MAP: [i32; 3072] = [0; 3072];
static mut RIDGE: [i32; 64] = [0; 64];
static mut BOUNDARY: [i32; 64] = [0; 64];

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Computes exact nearest-hub squared distances with separable one-dimensional lower envelopes.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut district: i32 = 0;
  while district < 22 {
    let mut x: i32 = 0;
    while x < 3072 {
      BASE_MAP[(x) as usize] = 16384;
      if ((((x * 97) + ((x / 29) * 43)) + (17 * district)) % 199) < 4 {
        BASE_MAP[(x) as usize] = 0;
      }
      x = x + 1;
    }
    let mut axis: i32 = 0;
    while axis < 2 {
      let mut lines: i32 = 48;
      let mut span: i32 = 64;
      let mut stride: i32 = 1;
      if axis == 1 {
        lines = 64;
        span = 48;
        stride = 64;
      }
      let mut line_id: i32 = 0;
      while line_id < lines {
        let mut origin: i32 = line_id * 64;
        if axis == 1 {
          origin = line_id;
        }
        let mut size: i32 = 1;
        RIDGE[(0) as usize] = 0;
        BOUNDARY[(0) as usize] = (-16384);
        let mut pos: i32 = 1;
        while pos < span {
          let mut p: i32 = origin + (pos * stride);
          let mut current: i32 = BASE_MAP[(p) as usize];
          if axis == 1 {
            current = HORIZONTAL[(p) as usize];
          }
          let mut start_at: i32 = 0;
          let mut searching: i32 = 1;
          while searching > 0 {
            let mut prior: i32 = RIDGE[(size - 1) as usize];
            let mut q: i32 = origin + (prior * stride);
            let mut previous: i32 = BASE_MAP[(q) as usize];
            if axis == 1 {
              previous = HORIZONTAL[(q) as usize];
            }
            let mut numerator: i32 = ((current + (pos * pos)) - previous) - (prior * prior);
            let mut denominator: i32 = 2 * (pos - prior);
            start_at = numerator / denominator;
            if (numerator > 0 && (numerator % denominator) > 0) {
              start_at = start_at + 1;
            }
            if start_at > BOUNDARY[(size - 1) as usize] {
              searching = 0;
            } else {
              size = size - 1;
            }
          }
          RIDGE[(size) as usize] = pos;
          BOUNDARY[(size) as usize] = start_at;
          size = size + 1;
          pos = pos + 1;
        }
        let mut v: i32 = 0;
        pos = 0;
        while pos < span {
          let mut next_id: i32 = v + 1;
          let mut choosing: i32 = 1;
          while (next_id < size && choosing > 0) {
            if BOUNDARY[(next_id) as usize] <= pos {
              v = next_id;
              next_id = next_id + 1;
            } else {
              choosing = 0;
            }
          }
          let mut source_id: i32 = RIDGE[(v) as usize];
          let mut delta: i32 = pos - source_id;
          let mut q: i32 = origin + (source_id * stride);
          let mut p: i32 = origin + (pos * stride);
          if axis == 0 {
            HORIZONTAL[(p) as usize] = BASE_MAP[(q) as usize] + (delta * delta);
          } else {
            RESULT_MAP[(p) as usize] = HORIZONTAL[(q) as usize] + (delta * delta);
          }
          pos = pos + 1;
        }
        line_id = line_id + 1;
      }
      axis = axis + 1;
    }
    x = 0;
    while x < 3072 {
      digest = mix(digest, RESULT_MAP[(x) as usize]);
      x = x + 1;
    }
    district = district + 1;
  }
  return digest;
}
