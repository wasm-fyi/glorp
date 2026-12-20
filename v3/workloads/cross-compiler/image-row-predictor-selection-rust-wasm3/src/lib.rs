#![no_std]
#![allow(unused_mut, unused_parens)]

extern "C" {
    fn glorp_abort() -> !;
}

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    unsafe { glorp_abort() }
}

static mut ORIGINAL: [i32; 4096] = [0; 4096];
static mut RESIDUALS: [i32; 4096] = [0; 4096];
static mut RESTORED: [i32; 4096] = [0; 4096];
static mut MODES: [i32; 64] = [0; 64];

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Evaluates five lossless image row predictors, records residual choices, and reconstructs filtered scanlines.
unsafe fn image_predictor(mode: i32, a: i32, b: i32, c: i32) -> i32 {
  let mut value: i32 = 0;
  if mode == 1 {
    value = a;
  } else if mode == 2 {
    value = b;
  } else if mode == 3 {
    value = (a + b) / 2;
  } else if mode == 4 {
    let mut guess: i32 = (a + b) - c;
    let mut da: i32 = guess - a;
    let mut db: i32 = guess - b;
    let mut dc: i32 = guess - c;
    if da < 0 {
      da = 0 - da;
    }
    if db < 0 {
      db = 0 - db;
    }
    if dc < 0 {
      dc = 0 - dc;
    }
    value = c;
    if (da <= db && da <= dc) {
      value = a;
    } else if db <= dc {
      value = b;
    }
  }
  return value;
}
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut frame: i32 = 0;
  while frame < 24 {
    let mut pixel: i32 = 0;
    while pixel < 4096 {
      let mut x: i32 = pixel % 64;
      let mut y: i32 = pixel / 64;
      let mut pattern: i32 = ((((x * 31) + (y * 43)) + (((x / 9) * (y / 7)) * 71)) + (frame * 41)) % 256;
      if ((((x / 16) + (y / 17)) + frame) % 3) == 0 {
        pattern = (((x * 13) + (y * 7)) + (frame * 17)) % 256;
      }
      ORIGINAL[(pixel) as usize] = pattern;
      pixel = pixel + 1;
    }
    let mut row: i32 = 0;
    while row < 64 {
      let mut mode: i32 = 0;
      let mut chosen: i32 = 0;
      let mut winning: i32 = 100000;
      while mode < 5 {
        let mut col: i32 = 0;
        let mut cost: i32 = 0;
        while col < 64 {
          pixel = (row * 64) + col;
          let mut a: i32 = 0;
          let mut b: i32 = 0;
          let mut c: i32 = 0;
          if col > 0 {
            a = ORIGINAL[(pixel - 1) as usize];
          }
          if row > 0 {
            b = ORIGINAL[(pixel - 64) as usize];
            if col > 0 {
              c = ORIGINAL[(pixel - 65) as usize];
            }
          }
          let mut prediction: i32 = image_predictor(mode, a, b, c);
          let mut error_value: i32 = ((ORIGINAL[(pixel) as usize] - prediction) + 256) % 256;
          if error_value > 127 {
            error_value = 256 - error_value;
          }
          cost = cost + error_value;
          col = col + 1;
        }
        if cost < winning {
          winning = cost;
          chosen = mode;
        }
        mode = mode + 1;
      }
      MODES[(row) as usize] = chosen;
      digest = mix(digest, chosen);
      let mut col: i32 = 0;
      while col < 64 {
        pixel = (row * 64) + col;
        let mut a: i32 = 0;
        let mut b: i32 = 0;
        let mut c: i32 = 0;
        if col > 0 {
          a = ORIGINAL[(pixel - 1) as usize];
        }
        if row > 0 {
          b = ORIGINAL[(pixel - 64) as usize];
          if col > 0 {
            c = ORIGINAL[(pixel - 65) as usize];
          }
        }
        let mut prediction: i32 = image_predictor(chosen, a, b, c);
        RESIDUALS[(pixel) as usize] = ((ORIGINAL[(pixel) as usize] - prediction) + 256) % 256;
        col = col + 1;
      }
      row = row + 1;
    }
    pixel = 0;
    while pixel < 4096 {
      let mut a: i32 = 0;
      let mut b: i32 = 0;
      let mut c: i32 = 0;
      if (pixel % 64) > 0 {
        a = RESTORED[(pixel - 1) as usize];
      }
      if pixel >= 64 {
        b = RESTORED[(pixel - 64) as usize];
        if (pixel % 64) > 0 {
          c = RESTORED[(pixel - 65) as usize];
        }
      }
      let mut mode: i32 = MODES[(pixel / 64) as usize];
      let mut prediction: i32 = image_predictor(mode, a, b, c);
      RESTORED[(pixel) as usize] = (RESIDUALS[(pixel) as usize] + prediction) % 256;
      digest = mix(digest, RESTORED[(pixel) as usize]);
      pixel = pixel + 1;
    }
    frame = frame + 1;
  }
  return digest;
}
