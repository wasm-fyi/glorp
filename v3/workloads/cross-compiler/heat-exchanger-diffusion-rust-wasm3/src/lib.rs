#![no_std]
#![allow(unused_mut, unused_parens)]

extern "C" {
    fn glorp_abort() -> !;
}

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    unsafe { glorp_abort() }
}

static mut TEMPERATURES: [i32; 2304] = [0; 2304];
static mut NEXT_TEMPERATURE: [i32; 2304] = [0; 2304];
static mut CONDUCTIVITY: [i32; 2304] = [0; 2304];

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Advances a two-material heat exchanger with a conservative stencil, inlet conditions and buffered time steps.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut experiment: i32 = 0;
  while experiment < 18 {
    let mut cell: i32 = 0;
    while cell < 2304 {
      let mut x: i32 = cell % 48;
      let mut y: i32 = cell / 48;
      TEMPERATURES[(cell) as usize] = 1150 + ((((x * 19) + (y * 31)) + (experiment * 37)) % 630);
      CONDUCTIVITY[(cell) as usize] = 1 + ((((x / 7) * (y / 5)) + experiment) % 4);
      cell = cell + 1;
    }
    let mut tick: i32 = 0;
    while tick < 32 {
      cell = 0;
      while cell < 2304 {
        let mut x: i32 = cell % 48;
        let mut y: i32 = cell / 48;
        let mut here: i32 = TEMPERATURES[(cell) as usize];
        let mut update: i32 = 0;
        if x > 0 {
          let mut conduct: i32 = CONDUCTIVITY[(cell) as usize] + CONDUCTIVITY[(cell - 1) as usize];
          update = update + (conduct * (TEMPERATURES[(cell - 1) as usize] - here));
        } else {
          update = update + (3 * (500 - here));
        }
        if x < 47 {
          let mut conduct: i32 = CONDUCTIVITY[(cell) as usize] + CONDUCTIVITY[(cell + 1) as usize];
          update = update + (conduct * (TEMPERATURES[(cell + 1) as usize] - here));
        } else {
          update = update + (3 * (800 - here));
        }
        if y > 0 {
          let mut conduct: i32 = CONDUCTIVITY[(cell) as usize] + CONDUCTIVITY[(cell - 48) as usize];
          update = update + (conduct * (TEMPERATURES[(cell - 48) as usize] - here));
        } else {
          update = update + (2 * ((3200 + (((tick * experiment) + (x * 31)) % 440)) - here));
        }
        if y < 47 {
          let mut conduct: i32 = CONDUCTIVITY[(cell) as usize] + CONDUCTIVITY[(cell + 48) as usize];
          update = update + (conduct * (TEMPERATURES[(cell + 48) as usize] - here));
        } else {
          update = update + (2 * ((2940 + (((x * experiment) + (tick * 17)) % 390)) - here));
        }
        NEXT_TEMPERATURE[(cell) as usize] = here + (update / 40);
        cell = cell + 1;
      }
      cell = 0;
      while cell < 2304 {
        TEMPERATURES[(cell) as usize] = NEXT_TEMPERATURE[(cell) as usize];
        cell = cell + 1;
      }
      tick = tick + 1;
    }
    cell = 0;
    while cell < 2304 {
      digest = mix(digest, TEMPERATURES[(cell) as usize]);
      cell = cell + 1;
    }
    experiment = experiment + 1;
  }
  return digest;
}
