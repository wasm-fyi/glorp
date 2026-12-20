#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut OCCUPIED_UNTIL: [i32; 64] = [0; 64];
static mut TRAIN_RUNS: [i32; 96] = [0; 96];
static mut RESERVATION: [i32; 96] = [0; 96];

#[inline(never)]
unsafe fn reset_working_set() {
    core::ptr::write_bytes(core::ptr::addr_of_mut!(OCCUPIED_UNTIL).cast::<i32>(), 0, 64);
}

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Simulates priority train reservations across ordered track blocks with time based siding release and clearances.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut dispatch: i32 = 0;
  while dispatch < 48 {
    reset_working_set();
    let mut block_id: i32 = 0;
    let mut train: i32 = 0;
    while train < 96 {
      TRAIN_RUNS[(train) as usize] = ((train * 19) + (dispatch * 7)) % 37;
      RESERVATION[(train) as usize] = 1 + (((train * 29) + (dispatch * 5)) % 23);
      train = train + 1;
    }
    train = 0;
    while train < 96 {
      let mut start: i32 = ((train * 23) + (dispatch * 11)) % 61;
      let mut time_slot: i32 = TRAIN_RUNS[(train) as usize] + (train / 7);
      let mut span: i32 = 2 + (((train * 13) + dispatch) % 17);
      let mut position: i32 = 0;
      while position < span {
        block_id = (start + (position * (1 + (train % 4)))) % 64;
        if OCCUPIED_UNTIL[(block_id) as usize] > time_slot {
          time_slot = OCCUPIED_UNTIL[(block_id) as usize];
        }
        time_slot = (time_slot + 1) + (RESERVATION[(train) as usize] % 4);
        OCCUPIED_UNTIL[(block_id) as usize] = (time_slot + 2) + RESERVATION[(train) as usize];
        position = position + 1;
      }
      digest = mix(digest, time_slot);
      train = train + 1;
    }
    block_id = 0;
    while block_id < 64 {
      digest = mix(digest, OCCUPIED_UNTIL[(block_id) as usize]);
      block_id = block_id + 1;
    }
    dispatch = dispatch + 1;
  }
  return digest;
}
