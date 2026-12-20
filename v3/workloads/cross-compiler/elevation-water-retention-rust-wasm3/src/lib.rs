#![no_std]
#![allow(unused_mut, unused_parens)]

extern "C" {
    fn glorp_abort() -> !;
}

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    unsafe { glorp_abort() }
}

static mut HEIGHTS: [i32; 1792] = [0; 1792];
static mut LEVELS: [i32; 1792] = [0; 1792];
static mut HEAP_CELL: [i32; 1792] = [0; 1792];
static mut HEAP_LEVEL: [i32; 1792] = [0; 1792];

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Computes fill levels and stormwater storage for tiled terrain with a boundary-seeded priority flood.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut storm: i32 = 0;
  while storm < 16 {
    let mut used: i32 = 0;
    let mut cell: i32 = 0;
    while cell < 1792 {
      let mut x: i32 = cell % 56;
      let mut y: i32 = cell / 56;
      let mut height: i32 = 30 + ((((x * 37) + (y * 19)) + (storm * 31)) % 35);
      height = height + (((((x / 7) * (y / 5)) * 19) + (storm * 13)) % 107);
      HEIGHTS[(cell) as usize] = height;
      LEVELS[(cell) as usize] = 0;
      if (x == 0 || x == 55 || y == 0 || y == 31) {
        LEVELS[(cell) as usize] = height;
        let mut slot: i32 = used;
        let mut sorting: i32 = 1;
        while (slot > 0 && sorting > 0) {
          let mut parent: i32 = (slot - 1) / 2;
          if HEAP_LEVEL[(parent) as usize] > height {
            HEAP_LEVEL[(slot) as usize] = HEAP_LEVEL[(parent) as usize];
            HEAP_CELL[(slot) as usize] = HEAP_CELL[(parent) as usize];
            slot = parent;
          } else {
            sorting = 0;
          }
        }
        HEAP_LEVEL[(slot) as usize] = height;
        HEAP_CELL[(slot) as usize] = cell;
        used = used + 1;
      }
      cell = cell + 1;
    }
    while used > 0 {
      cell = HEAP_CELL[(0) as usize];
      let mut height: i32 = HEAP_LEVEL[(0) as usize];
      used = used - 1;
      let mut replacement: i32 = HEAP_CELL[(used) as usize];
      let mut priority: i32 = HEAP_LEVEL[(used) as usize];
      let mut slot: i32 = 0;
      let mut sorting: i32 = 1;
      while sorting > 0 {
        let mut child: i32 = (slot * 2) + 1;
        if child >= used {
          sorting = 0;
        } else {
          if (child + 1) < used {
            if HEAP_LEVEL[(child + 1) as usize] < HEAP_LEVEL[(child) as usize] {
              child = child + 1;
            }
          }
          if HEAP_LEVEL[(child) as usize] < priority {
            HEAP_LEVEL[(slot) as usize] = HEAP_LEVEL[(child) as usize];
            HEAP_CELL[(slot) as usize] = HEAP_CELL[(child) as usize];
            slot = child;
          } else {
            sorting = 0;
          }
        }
      }
      HEAP_LEVEL[(slot) as usize] = priority;
      HEAP_CELL[(slot) as usize] = replacement;
      let mut direction: i32 = 0;
      while direction < 4 {
        let mut neighbor: i32 = cell;
        if (direction == 0 && (cell % 56) > 0) {
          neighbor = cell - 1;
        } else if (direction == 1 && (cell % 56) < 55) {
          neighbor = cell + 1;
        } else if (direction == 2 && cell >= 56) {
          neighbor = cell - 56;
        } else if (direction == 3 && cell < 1736) {
          neighbor = cell + 56;
        }
        if LEVELS[(neighbor) as usize] == 0 {
          let mut cap: i32 = HEIGHTS[(neighbor) as usize];
          if cap < height {
            cap = height;
          }
          LEVELS[(neighbor) as usize] = cap;
          slot = used;
          sorting = 1;
          while (slot > 0 && sorting > 0) {
            let mut parent: i32 = (slot - 1) / 2;
            if HEAP_LEVEL[(parent) as usize] > cap {
              HEAP_LEVEL[(slot) as usize] = HEAP_LEVEL[(parent) as usize];
              HEAP_CELL[(slot) as usize] = HEAP_CELL[(parent) as usize];
              slot = parent;
            } else {
              sorting = 0;
            }
          }
          HEAP_LEVEL[(slot) as usize] = cap;
          HEAP_CELL[(slot) as usize] = neighbor;
          used = used + 1;
        }
        direction = direction + 1;
      }
    }
    cell = 0;
    while cell < 1792 {
      digest = mix(digest, (LEVELS[(cell) as usize] - HEIGHTS[(cell) as usize]));
      cell = cell + 1;
    }
    storm = storm + 1;
  }
  return digest;
}
