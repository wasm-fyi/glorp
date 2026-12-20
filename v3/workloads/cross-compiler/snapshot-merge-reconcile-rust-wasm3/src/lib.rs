#![no_std]
#![allow(unused_mut, unused_parens)]

extern "C" {
    fn glorp_abort() -> !;
}

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    unsafe { glorp_abort() }
}

static mut KEYS: [i32; 3072] = [0; 3072];
static mut CLOCKS: [i32; 3072] = [0; 3072];
static mut ENTRIES: [i32; 3072] = [0; 3072];
static mut HEADS: [i32; 3] = [0; 3];

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Reconciles three ordered catalog replicas using revision precedence, deletion tombstones and streamed checksums.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut shard: i32 = 0;
  while shard < 32 {
    let mut replica: i32 = 0;
    while replica < 3 {
      HEADS[(replica) as usize] = 0;
      let mut key: i32 = 0;
      let mut index: i32 = 0;
      while index < 1024 {
        key = key + ((((index * 29) + (shard * 13)) + (replica * 7)) % 4);
        let mut offset: i32 = (replica * 1024) + index;
        KEYS[(offset) as usize] = key;
        CLOCKS[(offset) as usize] = 1 + (((((key * 17) + (index * 37)) + (shard * 13)) + (replica * 23)) % 213);
        ENTRIES[(offset) as usize] = (((key * 13) + (index * 19)) + (replica * 31)) % 107;
        if (((key + (replica * 7)) + index) % 11) == 0 {
          ENTRIES[(offset) as usize] = 0;
        }
        index = index + 1;
      }
      replica = replica + 1;
    }
    let mut pending: i32 = 1;
    while pending > 0 {
      let mut key: i32 = 8192;
      replica = 0;
      while replica < 3 {
        let mut cursor: i32 = HEADS[(replica) as usize];
        if cursor < 1024 {
          let mut offset: i32 = (replica * 1024) + cursor;
          if KEYS[(offset) as usize] < key {
            key = KEYS[(offset) as usize];
          }
        }
        replica = replica + 1;
      }
      if key == 8192 {
        pending = 0;
      } else {
        let mut winning_clock: i32 = 0;
        let mut winning_value: i32 = 0;
        replica = 0;
        while replica < 3 {
          let mut cursor: i32 = HEADS[(replica) as usize];
          let mut reading: i32 = 1;
          while (cursor < 1024 && reading > 0) {
            let mut offset: i32 = (replica * 1024) + cursor;
            if KEYS[(offset) as usize] == key {
              if CLOCKS[(offset) as usize] >= winning_clock {
                winning_clock = CLOCKS[(offset) as usize];
                winning_value = ENTRIES[(offset) as usize];
              }
              cursor = cursor + 1;
            } else {
              reading = 0;
            }
          }
          HEADS[(replica) as usize] = cursor;
          replica = replica + 1;
        }
        if winning_value > 0 {
          digest = mix(digest, key);
          digest = mix(digest, ((winning_clock * 113) + winning_value));
        }
      }
    }
    digest = mix(digest, shard);
    shard = shard + 1;
  }
  return digest;
}
