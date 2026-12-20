#![no_std]
#![allow(unused_mut, unused_parens)]

extern "C" {
    fn glorp_abort() -> !;
}

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    unsafe { glorp_abort() }
}

static mut QUEUE_HEAD: [i32; 8] = [0; 8];
static mut QUEUE_TAIL: [i32; 8] = [0; 8];
static mut REMAINING: [i32; 8193] = [0; 8193];
static mut ARRIVAL: [i32; 8193] = [0; 8193];
static mut NEXT_TICKET: [i32; 8193] = [0; 8193];
static mut PROMOTED: [i32; 8193] = [0; 8193];

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Simulates priority-ordered processing with time-sliced service, arrivals, and aging promotion.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut desk: i32 = 0;
  while desk < 34 {
    let mut queue_id: i32 = 0;
    while queue_id < 8 {
      QUEUE_HEAD[(queue_id) as usize] = 0;
      QUEUE_TAIL[(queue_id) as usize] = 0;
      queue_id = queue_id + 1;
    }
    let mut next_id: i32 = 1;
    let mut tick: i32 = 0;
    let mut finished: i32 = 0;
    let mut waiting: i32 = 0;
    while tick < 4880 {
      if (((tick * 19) + (desk * 17)) % 13) < 4 {
        let mut ticket: i32 = next_id;
        next_id = next_id + 1;
        queue_id = (((ticket * 71) + ((ticket / 17) * 53)) + (desk * 31)) % 8;
        REMAINING[(ticket) as usize] = 1 + (((ticket * 43) + (desk * 17)) % 13);
        ARRIVAL[(ticket) as usize] = tick;
        PROMOTED[(ticket) as usize] = 0;
        NEXT_TICKET[(ticket) as usize] = 0;
        if QUEUE_HEAD[(queue_id) as usize] == 0 {
          QUEUE_HEAD[(queue_id) as usize] = ticket;
        } else {
          let mut tail_pos: i32 = QUEUE_TAIL[(queue_id) as usize];
          NEXT_TICKET[(tail_pos) as usize] = ticket;
        }
        QUEUE_TAIL[(queue_id) as usize] = ticket;
      }
      queue_id = 7;
      while queue_id > 0 {
        let mut ticket: i32 = QUEUE_HEAD[(queue_id) as usize];
        if (ticket > 0 && (tick - ARRIVAL[(ticket) as usize]) > (240 - (17 * queue_id))) {
          QUEUE_HEAD[(queue_id) as usize] = NEXT_TICKET[(ticket) as usize];
          if QUEUE_HEAD[(queue_id) as usize] == 0 {
            QUEUE_TAIL[(queue_id) as usize] = 0;
          }
          NEXT_TICKET[(ticket) as usize] = 0;
          PROMOTED[(ticket) as usize] = PROMOTED[(ticket) as usize] + 1;
          let mut faster: i32 = queue_id - 1;
          if QUEUE_HEAD[(faster) as usize] == 0 {
            QUEUE_HEAD[(faster) as usize] = ticket;
          } else {
            let mut tail_pos: i32 = QUEUE_TAIL[(faster) as usize];
            NEXT_TICKET[(tail_pos) as usize] = ticket;
          }
          QUEUE_TAIL[(faster) as usize] = ticket;
        }
        queue_id = queue_id - 1;
      }
      queue_id = 0;
      let mut scheduled: i32 = 0;
      while (queue_id < 8 && scheduled == 0) {
        if QUEUE_HEAD[(queue_id) as usize] != 0 {
          scheduled = queue_id + 1;
        }
        queue_id = queue_id + 1;
      }
      if scheduled > 0 {
        queue_id = scheduled - 1;
        let mut ticket: i32 = QUEUE_HEAD[(queue_id) as usize];
        REMAINING[(ticket) as usize] = REMAINING[(ticket) as usize] - 1;
        QUEUE_HEAD[(queue_id) as usize] = NEXT_TICKET[(ticket) as usize];
        if QUEUE_HEAD[(queue_id) as usize] == 0 {
          QUEUE_TAIL[(queue_id) as usize] = 0;
        }
        if REMAINING[(ticket) as usize] == 0 {
          finished = finished + 1;
          waiting = (waiting + tick) - ARRIVAL[(ticket) as usize];
          digest = mix(digest, ticket);
          digest = mix(digest, PROMOTED[(ticket) as usize]);
        } else {
          NEXT_TICKET[(ticket) as usize] = 0;
          if QUEUE_HEAD[(queue_id) as usize] == 0 {
            QUEUE_HEAD[(queue_id) as usize] = ticket;
          } else {
            let mut tail_pos: i32 = QUEUE_TAIL[(queue_id) as usize];
            NEXT_TICKET[(tail_pos) as usize] = ticket;
          }
          QUEUE_TAIL[(queue_id) as usize] = ticket;
        }
      }
      tick = tick + 1;
    }
    digest = mix(digest, finished);
    digest = mix(digest, waiting);
    desk = desk + 1;
  }
  return digest;
}
