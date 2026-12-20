#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut PIXELS: [i32; 4096] = [0; 4096];
static mut WEIGHTS: [i32; 512] = [0; 512];
static mut GROUP_LO: [i32; 16] = [0; 16];
static mut GROUP_HI: [i32; 16] = [0; 16];
static mut PALETTE: [i32; 16] = [0; 16];

#[inline(never)]
unsafe fn reset_working_set() {
    core::ptr::write_bytes(core::ptr::addr_of_mut!(WEIGHTS).cast::<i32>(), 0, 512);
}

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Selects a 16-color palette with weighted mixture splitting and remaps pixels by nearest color.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut frame: i32 = 0;
  while frame < 28 {
    reset_working_set();
    let mut index: i32 = 512;
    index = 0;
    while index < 4096 {
      let mut x: i32 = index % 64;
      let mut y: i32 = index / 64;
      let mut r: i32 = ((((x / 9) + (y / 15)) + (frame * 31)) + (index % 5)) % 8;
      let mut g: i32 = ((((y / 6) + (x / 11)) + (frame * 17)) + (index % 7)) % 8;
      let mut b: i32 = ((((x / 11) + (y / 13)) + (frame * 13)) + (index % 3)) % 8;
      let mut packed: i32 = ((r * 64) + (g * 8)) + b;
      PIXELS[(index) as usize] = packed;
      WEIGHTS[(packed) as usize] = WEIGHTS[(packed) as usize] + 1;
      index = index + 1;
    }
    GROUP_LO[(0) as usize] = 0;
    GROUP_HI[(0) as usize] = 511;
    let mut groups: i32 = 1;
    while groups < 16 {
      let mut selected: i32 = 0;
      let mut best: i32 = 0;
      let mut group_id: i32 = 0;
      while group_id < groups {
        let mut lo: i32 = GROUP_LO[(group_id) as usize];
        let mut hi: i32 = GROUP_HI[(group_id) as usize];
        let mut count: i32 = 0;
        let mut color: i32 = lo;
        while color <= hi {
          count = count + WEIGHTS[(color) as usize];
          color = color + 1;
        }
        let mut cost: i32 = count * (hi - lo);
        if cost > best {
          best = cost;
          selected = group_id;
        }
        group_id = group_id + 1;
      }
      let mut lo: i32 = GROUP_LO[(selected) as usize];
      let mut hi: i32 = GROUP_HI[(selected) as usize];
      let mut count: i32 = 0;
      let mut color: i32 = lo;
      while color <= hi {
        count = count + WEIGHTS[(color) as usize];
        color = color + 1;
      }
      color = lo;
      let mut left_count: i32 = WEIGHTS[(color) as usize];
      while ((2 * left_count) < count && color < (hi - 1)) {
        color = color + 1;
        left_count = left_count + WEIGHTS[(color) as usize];
      }
      GROUP_HI[(selected) as usize] = color;
      GROUP_LO[(groups) as usize] = color + 1;
      GROUP_HI[(groups) as usize] = hi;
      groups = groups + 1;
    }
    let mut group_id: i32 = 0;
    while group_id < groups {
      let mut color: i32 = GROUP_LO[(group_id) as usize];
      let mut count: i32 = 0;
      let mut sr: i32 = 0;
      let mut sg: i32 = 0;
      let mut sb: i32 = 0;
      while color <= GROUP_HI[(group_id) as usize] {
        let mut weight: i32 = WEIGHTS[(color) as usize];
        count = count + weight;
        sr = sr + (weight * (color / 64));
        sg = sg + (weight * ((color / 8) % 8));
        sb = sb + (weight * (color % 8));
        color = color + 1;
      }
      PALETTE[(group_id) as usize] = 0;
      if count > 0 {
        PALETTE[(group_id) as usize] = (((sr / count) * 64) + ((sg / count) * 8)) + (sb / count);
      }
      digest = mix(digest, PALETTE[(group_id) as usize]);
      group_id = group_id + 1;
    }
    index = 0;
    while index < 4096 {
      let mut color: i32 = PIXELS[(index) as usize];
      let mut r: i32 = color / 64;
      let mut g: i32 = (color / 8) % 8;
      let mut b: i32 = color % 8;
      let mut distance: i32 = 1000;
      let mut nearest: i32 = 0;
      group_id = 0;
      while group_id < groups {
        color = PALETTE[(group_id) as usize];
        let mut dr: i32 = r - (color / 64);
        let mut dg: i32 = g - ((color / 8) % 8);
        let mut db: i32 = b - (color % 8);
        let mut error_value: i32 = (((dr * dr) * 2) + ((dg * dg) * 3)) + (db * db);
        if error_value < distance {
          distance = error_value;
          nearest = group_id;
        }
        group_id = group_id + 1;
      }
      digest = mix(digest, nearest);
      index = index + 1;
    }
    frame = frame + 1;
  }
  return digest;
}
