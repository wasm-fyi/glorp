#![no_std]
#![allow(unused_mut, unused_parens)]

extern "C" {
    fn glorp_abort() -> !;
}

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    unsafe { glorp_abort() }
}

static mut FEATURE_ID: [i32; 744] = [0; 744];
static mut THRESHOLDS: [i32; 744] = [0; 744];
static mut MISSING_DIRECTION: [i32; 744] = [0; 744];
static mut LEAF_CLASS: [i32; 768] = [0; 768];
static mut SENSORS: [i32; 16] = [0; 16];
static mut SCORES: [i32; 8] = [0; 8];

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Executes a fixed-point decision forest over equipment readings with missing-value routing and class aggregation.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut scenario: i32 = 0;
  while scenario < 22 {
    let mut tree: i32 = 0;
    while tree < 24 {
      let mut node_id: i32 = 0;
      while node_id < 31 {
        let mut index: i32 = (tree * 31) + node_id;
        FEATURE_ID[(index) as usize] = (((tree * 19) + (node_id * 31)) + (scenario * 13)) % 16;
        THRESHOLDS[(index) as usize] = 80 + ((((index * 97) + (scenario * 83)) + ((index / 17) * 31)) % 364);
        MISSING_DIRECTION[(index) as usize] = (((tree * 71) + (node_id * 59)) + (scenario * 43)) % 2;
        node_id = node_id + 1;
      }
      let mut leaf: i32 = 0;
      while leaf < 32 {
        let mut index: i32 = (tree * 32) + leaf;
        LEAF_CLASS[(index) as usize] = (((index * 13) + ((index / 19) * 17)) + (scenario * 19)) % 8;
        leaf = leaf + 1;
      }
      tree = tree + 1;
    }
    let mut observation: i32 = 0;
    while observation < 1024 {
      let mut field: i32 = 0;
      while field < 16 {
        SENSORS[(field) as usize] = (((observation * (13 + (field * 17))) + (scenario * 31)) + ((observation / 23) * 19)) % 512;
        if ((((observation * 31) + (field * 37)) + (scenario * 23)) % 43) < 8 {
          SENSORS[(field) as usize] = (-1);
        }
        field = field + 1;
      }
      let mut class_id: i32 = 0;
      while class_id < 8 {
        SCORES[(class_id) as usize] = 0;
        class_id = class_id + 1;
      }
      tree = 0;
      while tree < 24 {
        let mut node_id: i32 = 0;
        while node_id < 31 {
          let mut index: i32 = (tree * 31) + node_id;
          field = FEATURE_ID[(index) as usize];
          let mut value: i32 = SENSORS[(field) as usize];
          let mut direction: i32 = MISSING_DIRECTION[(index) as usize];
          if value >= 0 {
            direction = 0;
            if value > THRESHOLDS[(index) as usize] {
              direction = 1;
            }
          }
          node_id = ((2 * node_id) + direction) + 1;
        }
        class_id = LEAF_CLASS[(((tree * 32) + node_id) - 31) as usize];
        SCORES[(class_id) as usize] = (SCORES[(class_id) as usize] + 1) + (tree % 4);
        tree = tree + 1;
      }
      let mut predicted: i32 = 0;
      class_id = 1;
      while class_id < 8 {
        if SCORES[(class_id) as usize] > SCORES[(predicted) as usize] {
          predicted = class_id;
        }
        class_id = class_id + 1;
      }
      digest = mix(digest, ((predicted * 128) + SCORES[(predicted) as usize]));
      observation = observation + 1;
    }
    scenario = scenario + 1;
  }
  return digest;
}
