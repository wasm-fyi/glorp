#![no_std]
#![allow(unused_mut, unused_parens)]

extern "C" {
    fn glorp_abort() -> !;
}

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    unsafe { glorp_abort() }
}

static mut PIXELS: [i32; 1728] = [0; 1728];
static mut WEIGHTS: [i32; 162] = [0; 162];
static mut FEATURES: [i32; 2904] = [0; 2904];

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Runs a quantized vision layer with grouped convolution, bias, activation and spatial max pooling.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut image_id: i32 = 0;
  while image_id < 24 {
    let mut pos: i32 = 0;
    while pos < 1728 {
      let mut channel: i32 = pos % 3;
      let mut x: i32 = (pos / 3) % 24;
      let mut y: i32 = pos / 72;
      PIXELS[(pos) as usize] = ((((((x * 71) + (y * 43)) + (((x / 7) * (y / 5)) * 11)) + (image_id * 37)) + (channel * 53)) % 127) - 63;
      pos = pos + 1;
    }
    pos = 0;
    while pos < 162 {
      WEIGHTS[(pos) as usize] = ((((pos * 19) + (image_id * 3)) + ((pos / 17) * 7)) % 17) - 8;
      pos = pos + 1;
    }
    let mut y: i32 = 0;
    while y < 22 {
      let mut x: i32 = 0;
      while x < 22 {
        let mut output_channel: i32 = 0;
        while output_channel < 6 {
          let mut sum: i32 = (((output_channel * 71) + (image_id * 31)) % 256) - 128;
          let mut channel: i32 = 0;
          while channel < 3 {
            if (channel % 2) == (output_channel % 2) {
              let mut index: i32 = 0;
              while index < 9 {
                let mut source_pos: i32 = (((y + (index / 3)) * 72) + ((x + (index % 3)) * 3)) + channel;
                let mut filter_pos: i32 = ((output_channel * 27) + (channel * 9)) + index;
                sum = sum + (PIXELS[(source_pos) as usize] * WEIGHTS[(filter_pos) as usize]);
                index = index + 1;
              }
            }
            channel = channel + 1;
          }
          sum = sum / 16;
          if sum < 0 {
            sum = 0;
          }
          if sum > 255 {
            sum = 255;
          }
          FEATURES[((((y * 22) + x) * 6) + output_channel) as usize] = sum;
          output_channel = output_channel + 1;
        }
        x = x + 1;
      }
      y = y + 1;
    }
    y = 0;
    while y < 22 {
      let mut x: i32 = 0;
      while x < 22 {
        let mut channel: i32 = 0;
        while channel < 6 {
          let mut p: i32 = (((y * 22) + x) * 6) + channel;
          let mut value: i32 = FEATURES[(p) as usize];
          if FEATURES[(p + 6) as usize] > value {
            value = FEATURES[(p + 6) as usize];
          }
          if FEATURES[(p + 132) as usize] > value {
            value = FEATURES[(p + 132) as usize];
          }
          if FEATURES[(p + 138) as usize] > value {
            value = FEATURES[(p + 138) as usize];
          }
          digest = mix(digest, value);
          channel = channel + 1;
        }
        x = x + 2;
      }
      y = y + 2;
    }
    image_id = image_id + 1;
  }
  return digest;
}
