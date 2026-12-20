#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut ZONE_LIGHT: [i32; 96] = [0; 96];
static mut LIGHTING_MINUTES: [i32; 96] = [0; 96];
static mut CURTAIN: [i32; 96] = [0; 96];

#[inline(never)]
unsafe fn reset_working_set() {
    core::ptr::write_bytes(core::ptr::addr_of_mut!(LIGHTING_MINUTES).cast::<i32>(), 0, 96);
    core::ptr::write_bytes(core::ptr::addr_of_mut!(CURTAIN).cast::<i32>(), 0, 96);
}

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Integrates moving exterior shadows across a greenhouse bay and resolves competing curtain levels.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut day: i32 = 0;
  while day < 30 {
    reset_working_set();
    let mut room: i32 = 0;
    let mut hour: i32 = 0;
    while hour < 112 {
      room = 0;
      while room < 96 {
        let mut shade: i32 = (((room * 37) + (7 * (hour / 5))) + (day * 19)) % 77;
        let mut solar: i32 = 48 + (((hour * 31) + (day * 11)) % 137);
        if shade < 28 {
          solar = (solar * (23 + shade)) / 63;
        }
        let mut desired: i32 = ((room + (3 * day)) % 37) + 101;
        if (solar > (desired + 19) && CURTAIN[(room) as usize] < 4) {
          CURTAIN[(room) as usize] = CURTAIN[(room) as usize] + 1;
        } else if (solar < (desired - 12) && CURTAIN[(room) as usize] > 0) {
          CURTAIN[(room) as usize] = CURTAIN[(room) as usize] - 1;
        }
        ZONE_LIGHT[(room) as usize] = (solar * (8 - CURTAIN[(room) as usize])) / 8;
        room = room + 1;
      }
      room = 0;
      while room < 96 {
        let mut diffuse: i32 = (((ZONE_LIGHT[(room) as usize] * 6) + ZONE_LIGHT[((room + 95) % 96) as usize]) + ZONE_LIGHT[((room + 1) % 96) as usize]) / 8;
        if diffuse >= 96 {
          LIGHTING_MINUTES[(room) as usize] = LIGHTING_MINUTES[(room) as usize] + 5;
        }
        room = room + 1;
      }
      hour = hour + 1;
    }
    room = 0;
    while room < 96 {
      digest = mix(digest, ((LIGHTING_MINUTES[(room) as usize] * 3) + CURTAIN[(room) as usize]));
      room = room + 1;
    }
    day = day + 1;
  }
  return digest;
}
