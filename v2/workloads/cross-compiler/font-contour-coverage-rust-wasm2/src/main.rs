#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut VERTICES_X: [i32; 20] = [0; 20];
static mut VERTICES_Y: [i32; 20] = [0; 20];
static mut CROSSINGS: [i32; 20] = [0; 20];
static mut COVERAGE: [i32; 64] = [0; 64];

#[inline(never)]
unsafe fn reset_working_set() {
    core::ptr::write_bytes(core::ptr::addr_of_mut!(COVERAGE).cast::<i32>(), 0, 64);
}

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Rasterizes deterministic polygonal glyph outlines with scanline edge intersections and even-odd supersampling.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut glyph: i32 = 0;
  while glyph < 48 {
    let mut vertex: i32 = 0;
    while vertex < 20 {
      let mut x: i32 = 18 + (((vertex * 37) + (glyph * 17)) % 29);
      let mut y: i32 = 8 + (((vertex * 73) + (glyph * 23)) % 112);
      if (vertex % 10) >= 5 {
        x = 102 - x;
      }
      VERTICES_X[(vertex) as usize] = x;
      VERTICES_Y[(vertex) as usize] = y;
      vertex = vertex + 1;
    }
    let mut row: i32 = 0;
    while row < 64 {
      reset_working_set();
      let mut col: i32 = 64;
      let mut subpixel: i32 = 0;
      while subpixel < 2 {
        let mut position: i32 = (2 * row) + subpixel;
        let mut n: i32 = 0;
        vertex = 0;
        while vertex < 20 {
          let mut next_vertex: i32 = vertex + 1;
          if (vertex % 10) == 9 {
            next_vertex = vertex - 9;
          }
          let mut low: i32 = vertex;
          let mut high: i32 = next_vertex;
          if VERTICES_Y[(low) as usize] > VERTICES_Y[(high) as usize] {
            low = next_vertex;
            high = vertex;
          }
          let mut y_low: i32 = VERTICES_Y[(low) as usize];
          let mut y_high: i32 = VERTICES_Y[(high) as usize];
          if (position >= y_low && position < y_high) {
            let mut x_low: i32 = VERTICES_X[(low) as usize];
            let mut x_high: i32 = VERTICES_X[(high) as usize];
            let mut dy: i32 = y_high - y_low;
            let mut numerator: i32 = (x_low * (y_high - position)) + (x_high * (position - y_low));
            let mut crossing: i32 = numerator / dy;
            let mut slot: i32 = n;
            let mut moving: i32 = 1;
            while (slot > 0 && moving > 0) {
              if CROSSINGS[(slot - 1) as usize] > crossing {
                CROSSINGS[(slot) as usize] = CROSSINGS[(slot - 1) as usize];
                slot = slot - 1;
              } else {
                moving = 0;
              }
            }
            CROSSINGS[(slot) as usize] = crossing;
            n = n + 1;
          }
          vertex = vertex + 1;
        }
        let mut pair_index: i32 = 0;
        while (pair_index + 1) < n {
          let mut px: i32 = CROSSINGS[(pair_index) as usize];
          let mut stop: i32 = CROSSINGS[(pair_index + 1) as usize];
          while px < stop {
            col = px / 2;
            COVERAGE[(col) as usize] = COVERAGE[(col) as usize] + 1;
            px = px + 1;
          }
          pair_index = pair_index + 2;
        }
        subpixel = subpixel + 1;
      }
      col = 0;
      while col < 64 {
        digest = mix(digest, COVERAGE[(col) as usize]);
        col = col + 1;
      }
      row = row + 1;
    }
    glyph = glyph + 1;
  }
  return digest;
}
