#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut X_VALUES: [i32; 768] = [0; 768];
static mut Y_VALUES: [i32; 768] = [0; 768];
static mut BUCKET_HEAD: [i32; 1024] = [0; 1024];
static mut BUCKET_NEXT: [i32; 769] = [0; 769];
static mut HULL_STACK: [i32; 1536] = [0; 1536];

#[inline(never)]
unsafe fn reset_working_set() {
    core::ptr::write_bytes(core::ptr::addr_of_mut!(BUCKET_HEAD).cast::<i32>(), 0, 1024);
}

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Constructs convex parcel boundaries using an integer monotone-chain hull over bucket-sorted survey points.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut parcel: i32 = 0;
  while parcel < 26 {
    reset_working_set();
    let mut x: i32 = 1024;
    let mut point: i32 = 1;
    while point <= 768 {
      x = ((point * 89) + (parcel * 31)) % 1024;
      BUCKET_NEXT[(point) as usize] = BUCKET_HEAD[(x) as usize];
      BUCKET_HEAD[(x) as usize] = point;
      point = point + 1;
    }
    x = 0;
    point = 0;
    while x < 1024 {
      let mut candidate: i32 = BUCKET_HEAD[(x) as usize];
      if candidate > 0 {
        X_VALUES[(point) as usize] = x;
        Y_VALUES[(point) as usize] = (((candidate * 83) + ((candidate / 17) * 59)) + (parcel * 23)) % 1024;
        point = point + 1;
      }
      x = x + 1;
    }
    let mut used: i32 = 0;
    let mut pass_id: i32 = 0;
    while pass_id < 2 {
      let mut c: i32 = 0;
      let mut threshold: i32 = used;
      while c < point {
        let mut i: i32 = c;
        if pass_id > 0 {
          i = (point - c) - 1;
        }
        let mut dropping: i32 = 1;
        while (used >= (threshold + 2) && dropping > 0) {
          let mut a: i32 = HULL_STACK[(used - 2) as usize];
          let mut b: i32 = HULL_STACK[(used - 1) as usize];
          let mut turn: i32 = ((X_VALUES[(b) as usize] - X_VALUES[(a) as usize]) * (Y_VALUES[(i) as usize] - Y_VALUES[(a) as usize])) - ((Y_VALUES[(b) as usize] - Y_VALUES[(a) as usize]) * (X_VALUES[(i) as usize] - X_VALUES[(a) as usize]));
          if turn <= 0 {
            used = used - 1;
          } else {
            dropping = 0;
          }
        }
        HULL_STACK[(used) as usize] = i;
        used = used + 1;
        c = c + 1;
      }
      used = used - 1;
      pass_id = pass_id + 1;
    }
    let mut i: i32 = 0;
    let mut area2: i32 = 0;
    while i < used {
      let mut current: i32 = HULL_STACK[(i) as usize];
      let mut successor: i32 = HULL_STACK[((i + 1) % used) as usize];
      area2 = (area2 + (X_VALUES[(current) as usize] * Y_VALUES[(successor) as usize])) - (Y_VALUES[(current) as usize] * X_VALUES[(successor) as usize]);
      i = i + 1;
    }
    digest = mix(digest, used);
    digest = mix(digest, area2);
    parcel = parcel + 1;
  }
  return digest;
}
