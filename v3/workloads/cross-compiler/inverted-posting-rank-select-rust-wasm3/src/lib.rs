#![no_std]
#![allow(unused_mut, unused_parens)]

extern "C" {
    fn glorp_abort() -> !;
}

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    unsafe { glorp_abort() }
}

static mut POSTING: [i32; 6144] = [0; 6144];
static mut BLOCK_COUNT: [i32; 96] = [0; 96];

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Updates an inverted posting bitmap and answers offset ranks and selected document positions.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut index_id: i32 = 0;
  while index_id < 32 {
    let mut group: i32 = 0;
    let mut total: i32 = 0;
    while group < 96 {
      BLOCK_COUNT[(group) as usize] = 0;
      let mut local_pos: i32 = 0;
      while local_pos < 64 {
        let mut doc: i32 = (group * 64) + local_pos;
        let mut match_id: i32 = 0;
        if ((((doc * 83) + ((doc / 17) * 193)) + (index_id * 71)) % 109) < 37 {
          match_id = 1;
        }
        POSTING[(doc) as usize] = match_id;
        BLOCK_COUNT[(group) as usize] = BLOCK_COUNT[(group) as usize] + match_id;
        total = total + match_id;
        local_pos = local_pos + 1;
      }
      group = group + 1;
    }
    let mut query_id: i32 = 0;
    while query_id < 3072 {
      let mut doc: i32 = (((query_id * 193) + ((query_id / 71) * 83)) + (index_id * 137)) % 6144;
      group = doc / 64;
      if (query_id % 4) == 1 {
        let mut difference: i32 = 1 - (2 * POSTING[(doc) as usize]);
        POSTING[(doc) as usize] = 1 - POSTING[(doc) as usize];
        BLOCK_COUNT[(group) as usize] = BLOCK_COUNT[(group) as usize] + difference;
        total = total + difference;
      } else if (query_id % 4) == 2 {
        let mut wanted: i32 = 1 + (((query_id * 181) + (index_id * 173)) % total);
        group = 0;
        let mut advancing: i32 = 1;
        while advancing > 0 {
          if wanted > BLOCK_COUNT[(group) as usize] {
            wanted = wanted - BLOCK_COUNT[(group) as usize];
            group = group + 1;
          } else {
            advancing = 0;
          }
        }
        doc = group * 64;
        while wanted > 0 {
          wanted = wanted - POSTING[(doc) as usize];
          doc = doc + 1;
        }
        digest = mix(digest, (doc - 1));
      } else {
        let mut earlier: i32 = 0;
        let mut rank: i32 = 0;
        while earlier < group {
          rank = rank + BLOCK_COUNT[(earlier) as usize];
          earlier = earlier + 1;
        }
        let mut cursor: i32 = group * 64;
        while cursor < doc {
          rank = rank + POSTING[(cursor) as usize];
          cursor = cursor + 1;
        }
        digest = mix(digest, rank);
      }
      query_id = query_id + 1;
    }
    digest = mix(digest, total);
    index_id = index_id + 1;
  }
  return digest;
}
