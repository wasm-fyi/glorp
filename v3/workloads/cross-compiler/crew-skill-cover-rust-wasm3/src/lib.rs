#![no_std]
#![allow(unused_mut, unused_parens)]

extern "C" {
    fn glorp_abort() -> !;
}

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    unsafe { glorp_abort() }
}

static mut OPTIMAL: [i32; 512] = [0; 512];
static mut NEXT_COST: [i32; 512] = [0; 512];
static mut MERGED_MAP: [i32; 512] = [0; 512];

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Finds minimum-cost maintenance crews for required skill masks using snapshot dynamic programming.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut project: i32 = 0;
  while project < 48 {
    let mut subset: i32 = 0;
    while subset < 512 {
      OPTIMAL[(subset) as usize] = 20000;
      subset = subset + 1;
    }
    OPTIMAL[(0) as usize] = 0;
    let mut worker: i32 = 0;
    while worker < 57 {
      let mut skills: i32 = (((worker * 53) + (project * 31)) + ((worker / 11) * 173)) % 512;
      let mut charge: i32 = 31 + ((((worker * 71) + (project * 13)) + ((worker / 5) * 19)) % 877);
      subset = 0;
      while subset < 512 {
        NEXT_COST[(subset) as usize] = OPTIMAL[(subset) as usize];
        subset = subset + 1;
      }
      MERGED_MAP[(0) as usize] = skills;
      let mut stride: i32 = 1;
      while stride < 512 {
        let mut added: i32 = 0;
        if ((skills / stride) % 2) == 0 {
          added = stride;
        }
        subset = 0;
        while subset < stride {
          MERGED_MAP[(subset + stride) as usize] = MERGED_MAP[(subset) as usize] + added;
          subset = subset + 1;
        }
        stride = stride * 2;
      }
      subset = 0;
      while subset < 512 {
        let mut merged: i32 = MERGED_MAP[(subset) as usize];
        let mut quote: i32 = OPTIMAL[(subset) as usize] + charge;
        if quote < NEXT_COST[(merged) as usize] {
          NEXT_COST[(merged) as usize] = quote;
        }
        subset = subset + 1;
      }
      subset = 0;
      while subset < 512 {
        OPTIMAL[(subset) as usize] = NEXT_COST[(subset) as usize];
        subset = subset + 1;
      }
      worker = worker + 1;
    }
    let mut bit: i32 = 1;
    while bit < 512 {
      subset = 0;
      while subset < 512 {
        if ((subset / bit) % 2) == 0 {
          let mut bigger: i32 = subset + bit;
          if OPTIMAL[(bigger) as usize] < OPTIMAL[(subset) as usize] {
            OPTIMAL[(subset) as usize] = OPTIMAL[(bigger) as usize];
          }
        }
        subset = subset + 1;
      }
      bit = bit * 2;
    }
    subset = 0;
    while subset < 512 {
      digest = mix(digest, OPTIMAL[(subset) as usize]);
      subset = subset + 1;
    }
    project = project + 1;
  }
  return digest;
}
