#![no_std]
#![allow(unused_mut, unused_parens)]

extern "C" {
    fn glorp_abort() -> !;
}

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    unsafe { glorp_abort() }
}

static mut INPUT_VALUES: [i32; 2048] = [0; 2048];
static mut FULL_WIDTH: [i32; 33] = [0; 33];
static mut PACKED_BYTES: [i32; 4096] = [0; 4096];
static mut PATCHES: [i32; 2048] = [0; 2048];
static mut PATCH_SIGNATURES: [i32; 2048] = [0; 2048];

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Encodes narrow integer data pages with block bit widths and a sparse table of full-width exceptions.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut page: i32 = 0;
  while page < 32 {
    let mut pos: i32 = 0;
    while pos < 2048 {
      let mut value: i32 = (((pos * 73) + (page * 97)) + ((pos / 31) * 191)) % (31 + (29 * (((pos / 128) + page) % 13)));
      if (((pos * 31) + (page * 13)) % 97) < 4 {
        value = (value + 5300) + (((pos * 131) + (page * 173)) % 32768);
      }
      INPUT_VALUES[(pos) as usize] = value;
      pos = pos + 1;
    }
    let mut block_id: i32 = 0;
    let mut used: i32 = 0;
    let mut total_width: i32 = 0;
    let mut write_index: i32 = 0;
    let mut accumulator: i32 = 0;
    let mut factor: i32 = 1;
    while block_id < 32 {
      let mut index: i32 = block_id * 64;
      let mut width: i32 = 0;
      let mut power: i32 = 1;
      let mut more: i32 = 1;
      while more > 0 {
        let mut spikes: i32 = 0;
        let mut sample: i32 = 0;
        while sample < 64 {
          if INPUT_VALUES[(index + sample) as usize] >= power {
            spikes = spikes + 1;
          }
          sample = sample + 1;
        }
        if spikes <= 8 {
          more = 0;
        } else {
          width = width + 1;
          power = power * 2;
        }
      }
      FULL_WIDTH[(block_id) as usize] = power;
      total_width = total_width + (64 * width);
      let mut sample: i32 = 0;
      while sample < 64 {
        let mut value: i32 = INPUT_VALUES[(index + sample) as usize];
        accumulator = accumulator + ((value % power) * factor);
        factor = factor * power;
        while factor >= 256 {
          PACKED_BYTES[(write_index) as usize] = accumulator % 256;
          accumulator = accumulator / 256;
          factor = factor / 256;
          write_index = write_index + 1;
        }
        if value >= power {
          PATCHES[(used) as usize] = value;
          PATCH_SIGNATURES[(used) as usize] = index + sample;
          used = used + 1;
        }
        sample = sample + 1;
      }
      block_id = block_id + 1;
    }
    if factor > 1 {
      PACKED_BYTES[(write_index) as usize] = accumulator;
    }
    digest = mix(digest, total_width);
    digest = mix(digest, used);
    pos = 0;
    let mut next_patch: i32 = 0;
    let mut read_index: i32 = 0;
    accumulator = 0;
    factor = 1;
    while pos < 2048 {
      let mut width_index: i32 = pos / 64;
      let mut power: i32 = FULL_WIDTH[(width_index) as usize];
      while factor < power {
        accumulator = accumulator + (PACKED_BYTES[(read_index) as usize] * factor);
        factor = factor * 256;
        read_index = read_index + 1;
      }
      let mut value: i32 = accumulator % power;
      accumulator = accumulator / power;
      factor = factor / power;
      if next_patch < used {
        if PATCH_SIGNATURES[(next_patch) as usize] == pos {
          value = PATCHES[(next_patch) as usize];
          next_patch = next_patch + 1;
        }
      }
      digest = mix(digest, value);
      pos = pos + 1;
    }
    page = page + 1;
  }
  return digest;
}
