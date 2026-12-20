#![no_std]
#![allow(unused_mut, unused_parens)]

extern "C" {
    fn glorp_abort() -> !;
}

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    unsafe { glorp_abort() }
}

static mut TOKEN_STREAM: [i32; 8192] = [0; 8192];
static mut COSTS: [i32; 128] = [0; 128];
static mut LEAVES: [i32; 128] = [0; 128];
static mut MULTIPLIER: [i32; 128] = [0; 128];

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Parses nested assembly expressions into checked material costs, leaf counts and component depth.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut plant: i32 = 0;
  while plant < 30 {
    let mut used: i32 = 0;
    let mut batch: i32 = 0;
    while batch < 128 {
      let mut layers: i32 = 1 + (((batch * 37) + (plant * 13)) % 9);
      let mut level: i32 = 0;
      while level < layers {
        let mut count: i32 = 1 + ((((batch * 7) + (level * 17)) + (plant * 13)) % 3);
        TOKEN_STREAM[(used) as usize] = 1000 + count;
        TOKEN_STREAM[(used + 1) as usize] = 13 + ((((batch * 19) + (level * 31)) + (plant * 43)) % 113);
        used = used + 2;
        level = level + 1;
      }
      level = layers;
      while level > 0 {
        level = level - 1;
        TOKEN_STREAM[(used) as usize] = 21 + ((((batch * 17) + (level * 13)) + (plant * 37)) % 107);
        TOKEN_STREAM[(used + 1) as usize] = 0;
        used = used + 2;
      }
      batch = batch + 1;
    }
    let mut pos: i32 = 0;
    let mut depth: i32 = 0;
    let mut most_nested: i32 = 0;
    let mut total_cost: i32 = 0;
    let mut total_leaves: i32 = 0;
    while pos < used {
      let mut token: i32 = TOKEN_STREAM[(pos) as usize];
      if token >= 1000 {
        COSTS[(depth) as usize] = 0;
        LEAVES[(depth) as usize] = 0;
        MULTIPLIER[(depth) as usize] = token - 1000;
        depth = depth + 1;
        if depth > most_nested {
          most_nested = depth;
        }
      } else if token == 0 {
        depth = depth - 1;
        let mut product: i32 = COSTS[(depth) as usize] * MULTIPLIER[(depth) as usize];
        let mut count: i32 = LEAVES[(depth) as usize] * MULTIPLIER[(depth) as usize];
        if depth == 0 {
          total_cost = total_cost + product;
          total_leaves = total_leaves + count;
          digest = mix(digest, product);
          digest = mix(digest, count);
        } else {
          COSTS[(depth - 1) as usize] = COSTS[(depth - 1) as usize] + product;
          LEAVES[(depth - 1) as usize] = LEAVES[(depth - 1) as usize] + count;
        }
      } else {
        COSTS[(depth - 1) as usize] = COSTS[(depth - 1) as usize] + token;
        LEAVES[(depth - 1) as usize] = LEAVES[(depth - 1) as usize] + 1;
      }
      pos = pos + 1;
    }
    digest = mix(digest, (total_cost % 16777213));
    digest = mix(digest, total_leaves);
    digest = mix(digest, most_nested);
    plant = plant + 1;
  }
  return digest;
}
