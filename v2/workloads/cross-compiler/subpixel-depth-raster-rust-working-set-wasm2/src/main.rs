#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut DEPTH: [i32; 2304] = [0; 2304];
static mut MATERIALS: [i32; 2304] = [0; 2304];

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Rasterizes projected triangles at pixel centers using integer edges and interpolated depth.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut render_id: i32 = 0;
  while render_id < 16 {
    core::ptr::write_bytes((&raw mut MATERIALS).cast::<u8>(), 0, (2304 * 4) as usize);
    let mut cell: i32 = 0;
    while cell < 2304 {
      DEPTH[(cell) as usize] = 65536;
      cell = cell + 1;
    }
    let mut triangle: i32 = 0;
    while triangle < 160 {
      let mut x0: i32 = ((triangle * 97) + (render_id * 59)) % 190;
      let mut x1: i32 = (x0 + 3) + (((triangle * 31) + (render_id * 17)) % 34);
      let mut x2: i32 = x0 + (((triangle * 71) + (render_id * 19)) % 37);
      let mut y0: i32 = ((triangle * 43) + (render_id * 71)) % 190;
      let mut y1: i32 = y0 + (((triangle * 83) + (render_id * 13)) % 39);
      let mut y2: i32 = (y0 + 3) + (((triangle * 59) + (render_id * 29)) % 32);
      let mut z0: i32 = 32 + (((triangle * 71) + (render_id * 31)) % 919);
      let mut z1: i32 = 32 + (((triangle * 59) + (render_id * 53)) % 919);
      let mut z2: i32 = 32 + (((triangle * 131) + (render_id * 13)) % 919);
      let mut right: i32 = x1;
      if x2 > right {
        right = x2;
      }
      let mut bottom: i32 = y1;
      if y2 > bottom {
        bottom = y2;
      }
      let mut area: i32 = ((x1 - x0) * (y2 - y0)) - ((y1 - y0) * (x2 - x0));
      if area != 0 {
        let mut direction: i32 = 1;
        if area < 0 {
          area = 0 - area;
          direction = (-1);
        }
        let mut y: i32 = y0 / 4;
        while (y < 48 && ((y * 4) + 2) <= bottom) {
          let mut x: i32 = x0 / 4;
          while (x < 48 && ((x * 4) + 2) <= right) {
            let mut test_x: i32 = (x * 4) + 2;
            let mut test_y: i32 = (y * 4) + 2;
            let mut w0: i32 = (((x2 - x1) * (test_y - y1)) - ((y2 - y1) * (test_x - x1))) * direction;
            let mut w1: i32 = (((x0 - x2) * (test_y - y2)) - ((y0 - y2) * (test_x - x2))) * direction;
            let mut w2: i32 = (area - w0) - w1;
            if (w0 >= 0 && w1 >= 0 && w2 >= 0) {
              cell = (y * 48) + x;
              let mut estimated: i32 = (((w0 * z0) + (w1 * z1)) + (w2 * z2)) / area;
              if estimated < DEPTH[(cell) as usize] {
                DEPTH[(cell) as usize] = estimated;
                MATERIALS[(cell) as usize] = 1 + (((triangle * 31) + (render_id * 17)) % 79);
              }
            }
            x = x + 1;
          }
          y = y + 1;
        }
      }
      triangle = triangle + 1;
    }
    cell = 0;
    while cell < 2304 {
      if MATERIALS[(cell) as usize] > 0 {
        digest = mix(digest, cell);
        digest = mix(digest, ((MATERIALS[(cell) as usize] * 1024) + DEPTH[(cell) as usize]));
      }
      cell = cell + 1;
    }
    render_id = render_id + 1;
  }
  return digest;
}
