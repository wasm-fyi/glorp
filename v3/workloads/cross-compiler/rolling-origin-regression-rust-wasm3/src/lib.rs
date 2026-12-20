#![no_std]
#![allow(unused_mut, unused_parens)]

extern "C" {
    fn glorp_abort() -> !;
}

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    unsafe { glorp_abort() }
}

static mut PAST_INPUT: [i32; 89] = [0; 89];
static mut PAST_OUTPUT: [i32; 89] = [0; 89];

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Fits rolling fixed-point sensor calibration lines, predicting each incoming sample before updating the window.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut channel: i32 = 0;
  while channel < 32 {
    let mut n: i32 = 0;
    let mut slot: i32 = 0;
    let mut sx: i32 = 0;
    let mut sy: i32 = 0;
    let mut sxx: i32 = 0;
    let mut sxy: i32 = 0;
    let mut t: i32 = 0;
    while t < 8192 {
      let mut input_value: i32 = (((t * 37) + (channel * 13)) + ((t / 41) * 17)) % 128;
      let mut response: i32 = (160 + (input_value * (4 + (((t / 641) + channel) % 5)))) + (((t * 113) + (channel * 31)) % 61);
      if n > 4 {
        let mut variance: i32 = (n * sxx) - (sx * sx);
        let mut covariance: i32 = (n * sxy) - (sx * sy);
        let mut slope: i32 = 0;
        if variance > 0 {
          slope = (4 * covariance) / variance;
        }
        let mut center: i32 = sy / n;
        let mut origin: i32 = sx / n;
        let mut forecast: i32 = center + ((slope * (input_value - origin)) / 4);
        let mut deviation: i32 = response - forecast;
        if deviation < 0 {
          deviation = 0 - deviation;
        }
        digest = mix(digest, (((deviation * 31) + (4 * forecast)) + 8192));
      }
      if n == 89 {
        let mut old_x: i32 = PAST_INPUT[(slot) as usize];
        let mut old_y: i32 = PAST_OUTPUT[(slot) as usize];
        sx = sx - old_x;
        sy = sy - old_y;
        sxx = sxx - (old_x * old_x);
        sxy = sxy - (old_x * old_y);
      } else {
        n = n + 1;
      }
      PAST_INPUT[(slot) as usize] = input_value;
      PAST_OUTPUT[(slot) as usize] = response;
      sx = sx + input_value;
      sy = sy + response;
      sxx = sxx + (input_value * input_value);
      sxy = sxy + (input_value * response);
      slot = (slot + 1) % 89;
      t = t + 1;
    }
    channel = channel + 1;
  }
  return digest;
}
