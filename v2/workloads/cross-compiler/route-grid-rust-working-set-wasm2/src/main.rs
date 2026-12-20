#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut DIST: [i32; 768] = [0; 768];
static mut TODO: [i32; 768] = [0; 768];

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Dijkstra routing over a directed cost grid with intermittent blocked roads.
unsafe fn relax(here: i32, there: i32, weight: i32) -> i32 {
  if (TODO[(there) as usize] == 0 && (DIST[(here) as usize] + weight) < DIST[(there) as usize]) {
    DIST[(there) as usize] = DIST[(here) as usize] + weight;
  }
  return 0;
}
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut source: i32 = 0;
  while source < 8 {
    core::ptr::write_bytes((&raw mut TODO).cast::<u8>(), 0, (768 * 4) as usize);
    let mut i: i32 = 0;
    while i < 768 {
      DIST[(i) as usize] = 100000;
      i = i + 1;
    }
    DIST[(source * 91) as usize] = 0;
    let mut work: i32 = 0;
    while work < 768 {
      let mut here: i32 = (-1);
      let mut best: i32 = 100000;
      i = 0;
      while i < 768 {
        if (TODO[(i) as usize] == 0 && DIST[(i) as usize] < best) {
          here = i;
          best = DIST[(i) as usize];
        }
        i = i + 1;
      }
      if here < 0 {
        break;
      }
      TODO[(here) as usize] = 1;
      let mut cost: i32 = ((here * 97) + (source * 11)) % 31;
      if ((here % 32) != 0 && cost != 5) {
        let _ = relax(here, (here - 1), (cost + 1));
      }
      if ((here % 32) != 31 && cost != 7) {
        let _ = relax(here, (here + 1), (cost + 3));
      }
      if (here >= 32 && cost != 11) {
        let _ = relax(here, (here - 32), (((cost * 3) % 19) + 2));
      }
      if (here < 736 && cost != 13) {
        let _ = relax(here, (here + 32), (((cost * 7) % 23) + 1));
      }
      work = work + 1;
    }
    i = 0;
    while i < 768 {
      digest = mix(digest, DIST[(i) as usize]);
      i = i + 1;
    }
    source = source + 1;
  }
  return digest;
}
