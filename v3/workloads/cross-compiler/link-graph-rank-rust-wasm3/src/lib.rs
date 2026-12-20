#![no_std]
#![allow(unused_mut, unused_parens)]

extern "C" {
    fn glorp_abort() -> !;
}

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    unsafe { glorp_abort() }
}

static mut OFFSETS: [i32; 769] = [0; 769];
static mut LINKS: [i32; 6912] = [0; 6912];
static mut RANK_SCORES: [i32; 768] = [0; 768];
static mut NEXT_SCORES: [i32; 768] = [0; 768];

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Builds compressed adjacency for eight site crawls and computes fixed-point link rank.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut crawl: i32 = 0;
  while crawl < 8 {
    let mut page: i32 = 0;
    let mut used: i32 = 0;
    while page < 768 {
      OFFSETS[(page) as usize] = used;
      let mut degree: i32 = (((page * 7) + (page / 11)) + (crawl * 3)) % 10;
      let mut j: i32 = 0;
      while j < degree {
        let mut neighbor: i32 = ((((page * 13) + ((j * j) * 31)) + (j * (crawl + 47))) + (crawl * 11)) % 768;
        if j < 3 {
          neighbor = ((page / 24) * 24) + ((((page * 7) + (j * 5)) + crawl) % 24);
        }
        LINKS[(used) as usize] = neighbor;
        used = used + 1;
        j = j + 1;
      }
      RANK_SCORES[(page) as usize] = 10000;
      page = page + 1;
    }
    OFFSETS[(768) as usize] = used;
    let mut round: i32 = 0;
    while round < 36 {
      let mut dangling: i32 = 0;
      page = 0;
      while page < 768 {
        NEXT_SCORES[(page) as usize] = 0;
        page = page + 1;
      }
      page = 0;
      while page < 768 {
        let mut j: i32 = OFFSETS[(page) as usize];
        let mut edge_end: i32 = OFFSETS[(page + 1) as usize];
        if j == edge_end {
          dangling = dangling + RANK_SCORES[(page) as usize];
        } else {
          let mut current_rank: i32 = RANK_SCORES[(page) as usize];
          let mut share: i32 = current_rank / (edge_end - j);
          while j < edge_end {
            let mut neighbor: i32 = LINKS[(j) as usize];
            NEXT_SCORES[(neighbor) as usize] = NEXT_SCORES[(neighbor) as usize] + share;
            j = j + 1;
          }
        }
        page = page + 1;
      }
      page = 0;
      while page < 768 {
        RANK_SCORES[(page) as usize] = 1300 + (((NEXT_SCORES[(page) as usize] + (dangling / 768)) * 87) / 100);
        page = page + 1;
      }
      digest = mix(digest, dangling);
      round = round + 1;
    }
    page = 0;
    while page < 768 {
      digest = mix(digest, RANK_SCORES[(page) as usize]);
      page = page + 1;
    }
    crawl = crawl + 1;
  }
  return digest;
}
