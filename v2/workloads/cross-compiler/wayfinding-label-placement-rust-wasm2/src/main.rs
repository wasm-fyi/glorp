#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut OCCUPANCY: [i32; 3072] = [0; 3072];
static mut WEIGHT_MAP: [i32; 3072] = [0; 3072];
static mut FEATURE_X: [i32; 176] = [0; 176];
static mut FEATURE_Y: [i32; 176] = [0; 176];

#[inline(never)]
unsafe fn reset_working_set() {
    core::ptr::write_bytes(core::ptr::addr_of_mut!(OCCUPANCY).cast::<i32>(), 0, 3072);
}

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Places map labels at candidate anchors while scoring overlap, viewport clipping and crowding.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut map_tile: i32 = 0;
  while map_tile < 18 {
    reset_working_set();
    let mut pos: i32 = 0;
    while pos < 3072 {
      let mut col: i32 = pos % 64;
      let mut row: i32 = pos / 64;
      WEIGHT_MAP[(pos) as usize] = ((((col * 17) + (row * 29)) + (map_tile * 47)) + (((col / 7) * (row / 5)) * 13)) % 11;
      pos = pos + 1;
    }
    let mut feature: i32 = 0;
    while feature < 176 {
      let mut x: i32 = (((feature * 73) + (((feature / 13) * map_tile) * 17)) + (map_tile * 19)) % 64;
      let mut y: i32 = (((feature * 31) + (((feature / 11) * map_tile) * 17)) + (map_tile * 73)) % 48;
      if ((feature + map_tile) % 5) < 3 {
        x = 21 + (((feature * 97) + (map_tile * 17)) % 24);
        y = 12 + (((feature * 53) + (map_tile * 43)) % 21);
      }
      FEATURE_X[(feature) as usize] = x;
      FEATURE_Y[(feature) as usize] = y;
      OCCUPANCY[((y * 64) + x) as usize] = OCCUPANCY[((y * 64) + x) as usize] + 1;
      feature = feature + 1;
    }
    feature = 0;
    while feature < 176 {
      let mut width: i32 = 4 + (((feature * 13) + (map_tile * 17)) % 18);
      let mut height: i32 = 2 + (((feature * 43) + (map_tile * 31)) % 5);
      let mut chosen: i32 = 8;
      let mut best_x: i32 = 0;
      let mut best_y: i32 = 0;
      let mut winning: i32 = 1000000;
      let mut anchor: i32 = 0;
      while anchor < 8 {
        let mut left: i32 = FEATURE_X[(feature) as usize];
        let mut top: i32 = FEATURE_Y[(feature) as usize];
        if (anchor % 4) == 0 {
          left = left + 2;
        } else if (anchor % 4) == 1 {
          left = (left - width) - 1;
        } else if (anchor % 4) == 2 {
          left = left - (width / 2);
        } else {
          left = left - (width / 3);
        }
        if anchor < 4 {
          top = top + 1;
        } else {
          top = (top - height) - 1;
        }
        if (left >= 0 && top >= 0 && (left + width) <= 64 && (top + height) <= 48) {
          let mut score: i32 = anchor;
          let mut row: i32 = 0;
          while row < height {
            let mut col: i32 = 0;
            while col < width {
              pos = (((top + row) * 64) + left) + col;
              score = (score + WEIGHT_MAP[(pos) as usize]) + (OCCUPANCY[(pos) as usize] * 31);
              col = col + 1;
            }
            row = row + 1;
          }
          if score < winning {
            winning = score;
            chosen = anchor;
            best_x = left;
            best_y = top;
          }
        }
        anchor = anchor + 1;
      }
      digest = mix(digest, chosen);
      if chosen < 8 {
        let mut row: i32 = 0;
        while row < height {
          let mut col: i32 = 0;
          while col < width {
            pos = (((best_y + row) * 64) + best_x) + col;
            OCCUPANCY[(pos) as usize] = OCCUPANCY[(pos) as usize] + 1;
            col = col + 1;
          }
          row = row + 1;
        }
        digest = mix(digest, winning);
        digest = mix(digest, ((best_y * 64) + best_x));
      }
      feature = feature + 1;
    }
    map_tile = map_tile + 1;
  }
  return digest;
}
