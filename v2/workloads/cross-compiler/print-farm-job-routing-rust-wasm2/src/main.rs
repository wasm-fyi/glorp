#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut QUEUE_HEAD: [i32; 16] = [0; 16];
static mut QUEUE_TAIL: [i32; 16] = [0; 16];
static mut QUEUE_NEXT: [i32; 3456] = [0; 3456];
static mut JOB_STOCK: [i32; 3456] = [0; 3456];
static mut JOB_SHEETS: [i32; 3456] = [0; 3456];
static mut JOB_DUPLEX: [i32; 3456] = [0; 3456];
static mut JOB_COLOR: [i32; 3456] = [0; 3456];
static mut MACHINE_CLOCK: [i32; 96] = [0; 96];
static mut MACHINE_STOCK: [i32; 96] = [0; 96];
static mut MACHINE_PAGES: [i32; 96] = [0; 96];

#[inline(never)]
unsafe fn reset_working_set() {
    core::ptr::write_bytes(core::ptr::addr_of_mut!(QUEUE_HEAD).cast::<i32>(), 0, 16);
    core::ptr::write_bytes(core::ptr::addr_of_mut!(MACHINE_PAGES).cast::<i32>(), 0, 96);
}

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Routes mixed document batches through a print farm with deadline queues, paper changes and recurring service outages.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut shift: i32 = 0;
  while shift < 16 {
    reset_working_set();
    let mut bucket: i32 = 0;
    while bucket < 16 {
      QUEUE_TAIL[(bucket) as usize] = 0;
      bucket = bucket + 1;
    }
    let mut printer: i32 = 0;
    while printer < 96 {
      MACHINE_CLOCK[(printer) as usize] = ((printer * 19) + (shift * 7)) % 28;
      MACHINE_STOCK[(printer) as usize] = (printer + shift) % 8;
      printer = printer + 1;
    }
    let mut job: i32 = 0;
    while job < 3456 {
      let mut account: i32 = (((job * 193) + ((job / 17) * 87)) + (shift * 497)) % 997;
      let mut due: i32 = (((account * 311) + (job * 53)) + (shift * 29)) % 480;
      bucket = due / 30;
      JOB_STOCK[(job) as usize] = (account + (job / 11)) % 8;
      JOB_SHEETS[(job) as usize] = 2 + (((account * 71) + (job * 59)) % 889);
      JOB_DUPLEX[(job) as usize] = ((account / 7) + job) % 3;
      JOB_COLOR[(job) as usize] = ((account * 3) + (job / 13)) % 7;
      QUEUE_NEXT[(job) as usize] = 0;
      if QUEUE_HEAD[(bucket) as usize] == 0 {
        QUEUE_HEAD[(bucket) as usize] = job + 1;
      } else {
        QUEUE_NEXT[(QUEUE_TAIL[(bucket) as usize] - 1) as usize] = job + 1;
      }
      QUEUE_TAIL[(bucket) as usize] = job + 1;
      job = job + 1;
    }
    let mut late: i32 = 0;
    let mut setups: i32 = 0;
    let mut cleaning: i32 = 0;
    bucket = 0;
    while bucket < 16 {
      let mut token: i32 = QUEUE_HEAD[(bucket) as usize];
      while token > 0 {
        job = token - 1;
        let mut sheets: i32 = JOB_SHEETS[(job) as usize];
        let mut stock: i32 = JOB_STOCK[(job) as usize];
        let mut duplex: i32 = JOB_DUPLEX[(job) as usize];
        let mut color: i32 = JOB_COLOR[(job) as usize];
        let mut winner: i32 = 0;
        let mut best_end: i32 = 1000000;
        let mut changed_stock: i32 = 0;
        let mut service: i32 = 0;
        printer = 0;
        while printer < 96 {
          let mut capabilities: i32 = printer % 6;
          if ((color < 4 || capabilities > 1) && (duplex < 2 || (capabilities % 3) > 0)) {
            let mut setup: i32 = 0;
            if MACHINE_STOCK[(printer) as usize] != stock {
              setup = 9 + (stock * 2);
            }
            let mut maintenance: i32 = 0;
            if (MACHINE_PAGES[(printer) as usize] / 2600) != ((MACHINE_PAGES[(printer) as usize] + sheets) / 2600) {
              maintenance = 27 + (capabilities * 3);
            }
            let mut throughput: i32 = 13 + (((printer * 19) + (capabilities * 23)) % 49);
            if stock > 5 {
              throughput = throughput / 2;
            }
            let mut start_time: i32 = MACHINE_CLOCK[(printer) as usize];
            let mut release_time: i32 = bucket * 21;
            if start_time < release_time {
              start_time = release_time;
            }
            let mut finish: i32 = ((start_time + setup) + maintenance) + (((sheets + throughput) - 1) / throughput);
            if finish < best_end {
              winner = printer;
              best_end = finish;
              changed_stock = setup;
              service = maintenance;
            }
          }
          printer = printer + 1;
        }
        if best_end > ((bucket + 1) * 30) {
          late = late + (best_end - ((bucket + 1) * 30));
        }
        if changed_stock > 0 {
          setups = setups + 1;
        }
        if service > 0 {
          cleaning = cleaning + 1;
        }
        MACHINE_CLOCK[(winner) as usize] = best_end;
        MACHINE_STOCK[(winner) as usize] = stock;
        MACHINE_PAGES[(winner) as usize] = MACHINE_PAGES[(winner) as usize] + sheets;
        digest = mix(digest, (winner + (96 * (best_end % 113))));
        token = QUEUE_NEXT[(job) as usize];
      }
      bucket = bucket + 1;
    }
    digest = mix(digest, late);
    digest = mix(digest, setups);
    digest = mix(digest, cleaning);
    printer = 0;
    while printer < 96 {
      digest = mix(digest, MACHINE_PAGES[(printer) as usize]);
      printer = printer + 1;
    }
    shift = shift + 1;
  }
  return digest;
}
