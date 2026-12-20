#![no_std]
#![allow(unused_mut, unused_parens)]

extern "C" {
    fn glorp_abort() -> !;
}

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    unsafe { glorp_abort() }
}

static mut INTERCHANGE: [i32; 4096] = [0; 4096];

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Computes minimum interchange costs for every pair of stops across commuter timetable snapshots.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut snapshot: i32 = 0;
  while snapshot < 16 {
    let mut pos: i32 = 0;
    while pos < 4096 {
      let mut origin: i32 = pos / 64;
      let mut destination: i32 = pos % 64;
      let mut weight: i32 = 8192;
      if origin == destination {
        weight = 0;
      } else if ((((origin * 17) + (destination * 31)) + (snapshot * 13)) % 97) < 10 {
        weight = 1 + (((pos * 29) + (snapshot * 43)) % 149);
      } else if destination == ((origin + 1) % 64) {
        weight = 8 + ((origin + snapshot) % 23);
      }
      INTERCHANGE[(pos) as usize] = weight;
      pos = pos + 1;
    }
    let mut via: i32 = 0;
    while via < 64 {
      let mut origin: i32 = 0;
      while origin < 64 {
        let mut first_leg: i32 = INTERCHANGE[((origin * 64) + via) as usize];
        let mut destination: i32 = 0;
        while destination < 64 {
          pos = (origin * 64) + destination;
          let mut cost: i32 = first_leg + INTERCHANGE[((via * 64) + destination) as usize];
          if cost < INTERCHANGE[(pos) as usize] {
            INTERCHANGE[(pos) as usize] = cost;
          }
          destination = destination + 1;
        }
        origin = origin + 1;
      }
      via = via + 1;
    }
    pos = 0;
    while pos < 4096 {
      digest = mix(digest, INTERCHANGE[(pos) as usize]);
      pos = pos + 1;
    }
    snapshot = snapshot + 1;
  }
  return digest;
}
