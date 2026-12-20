#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut COLUMNS: [i32; 384] = [0; 384];
static mut BOUNDS: [i32; 4] = [0; 4];

#[inline(never)]
unsafe fn reset_working_set() {
    core::ptr::write_bytes(core::ptr::addr_of_mut!(COLUMNS).cast::<i32>(), 0, 384);
}

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Packs sprite rectangles into texture pages by skyline search with rotation and contact-based tie-breaking.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut atlas: i32 = 0;
  while atlas < 12 {
    reset_working_set();
    let mut x: i32 = 384;
    let mut page: i32 = 0;
    while page < 4 {
      BOUNDS[(page) as usize] = 0;
      page = page + 1;
    }
    let mut sprite: i32 = 0;
    while sprite < 120 {
      let mut natural_w: i32 = 5 + ((((sprite * 71) + ((sprite / 9) * 19)) + (atlas * 31)) % 29);
      let mut natural_h: i32 = 4 + ((((sprite * 31) + ((sprite / 11) * 47)) + (atlas * 17)) % 31);
      let mut winner_page: i32 = 4;
      let mut winner_x: i32 = 0;
      let mut winner_y: i32 = 0;
      let mut winner_w: i32 = 0;
      let mut winner_h: i32 = 0;
      let mut best: i32 = 999999;
      let mut contact: i32 = 999999;
      page = 0;
      while page < 4 {
        let mut rotate: i32 = 0;
        while rotate < 2 {
          let mut width: i32 = natural_w;
          let mut height: i32 = natural_h;
          if rotate == 1 {
            width = natural_h;
            height = natural_w;
          }
          x = 0;
          while (x + width) <= 96 {
            let mut base: i32 = (page * 96) + x;
            let mut y: i32 = 0;
            let mut sum: i32 = 0;
            let mut col: i32 = 0;
            while col < width {
              let mut level: i32 = COLUMNS[(base + col) as usize];
              if level > y {
                y = level;
              }
              sum = sum + level;
              col = col + 1;
            }
            let mut top: i32 = y + height;
            let mut gap: i32 = (width * y) - sum;
            if (top <= 384 && (top < best || (top == best && gap < contact))) {
              best = top;
              contact = gap;
              winner_page = page;
              winner_x = x;
              winner_y = y;
              winner_w = width;
              winner_h = height;
            }
            x = x + 4;
          }
          rotate = rotate + 1;
        }
        page = page + 1;
      }
      digest = mix(digest, winner_page);
      if winner_page < 4 {
        digest = mix(digest, winner_x);
        digest = mix(digest, winner_y);
        digest = mix(digest, ((winner_w * 64) + winner_h));
        let mut col: i32 = 0;
        while col < winner_w {
          COLUMNS[(((winner_page * 96) + winner_x) + col) as usize] = best;
          col = col + 1;
        }
        if best > BOUNDS[(winner_page) as usize] {
          BOUNDS[(winner_page) as usize] = best;
        }
      }
      sprite = sprite + 1;
    }
    page = 0;
    while page < 4 {
      digest = mix(digest, BOUNDS[(page) as usize]);
      page = page + 1;
    }
    atlas = atlas + 1;
  }
  return digest;
}
