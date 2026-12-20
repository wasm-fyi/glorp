#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut EDGE: [i32; 16384] = [0; 16384];
static mut FAIL: [i32; 1024] = [0; 1024];
static mut OUTPUT: [i32; 1024] = [0; 1024];
static mut QUEUE: [i32; 1024] = [0; 1024];

#[inline(never)]
unsafe fn reset_working_set() {
    core::ptr::write_bytes(core::ptr::addr_of_mut!(EDGE).cast::<i32>(), 0, 16384);
}

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Aho-Corasick matching over symbol streams with inherited suffix matches.
unsafe fn symbol(word: i32, offset: i32, dictionary: i32) -> i32 {
  return ((((word / (offset + 1)) * 37) + ((word % (offset + 3)) * 53)) + (offset * dictionary)) % 16;
}
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut dictionary: i32 = 0;
  while dictionary < 16 {
    reset_working_set();
    let mut i: i32 = 16384;
    i = 0;
    while i < 1024 {
      FAIL[(i) as usize] = 0;
      OUTPUT[(i) as usize] = 0;
      i = i + 1;
    }
    let mut nodes: i32 = 1;
    let mut word: i32 = 0;
    while word < 96 {
      let mut length: i32 = 2 + ((word + dictionary) % 8);
      let mut pos: i32 = 0;
      let mut state: i32 = 0;
      while pos < length {
        let mut key: i32 = (state * 16) + symbol(word, pos, dictionary);
        if EDGE[(key) as usize] == 0 {
          EDGE[(key) as usize] = nodes;
          nodes = nodes + 1;
        }
        state = EDGE[(key) as usize];
        pos = pos + 1;
      }
      OUTPUT[(state) as usize] = (OUTPUT[(state) as usize] + word) + 1;
      word = word + 1;
    }
    let mut read: i32 = 0;
    let mut written: i32 = 0;
    i = 0;
    while i < 16 {
      if EDGE[(i) as usize] != 0 {
        QUEUE[(written) as usize] = EDGE[(i) as usize];
        written = written + 1;
      }
      i = i + 1;
    }
    while read < written {
      let mut node: i32 = QUEUE[(read) as usize];
      read = read + 1;
      i = 0;
      while i < 16 {
        let mut slot: i32 = (node * 16) + i;
        let mut next: i32 = EDGE[(slot) as usize];
        let mut fallback: i32 = EDGE[((FAIL[(node) as usize] * 16) + i) as usize];
        if next == 0 {
          EDGE[(slot) as usize] = fallback;
        } else {
          FAIL[(next) as usize] = fallback;
          OUTPUT[(next) as usize] = OUTPUT[(next) as usize] + OUTPUT[(fallback) as usize];
          QUEUE[(written) as usize] = next;
          written = written + 1;
        }
        i = i + 1;
      }
    }
    let mut state: i32 = 0;
    i = 0;
    while i < 16384 {
      let mut slot: i32 = i % 29;
      let mut word: i32 = (((i / 29) * 37) + (dictionary * 13)) % 96;
      let mut ch: i32 = (((i * 893) + ((i / 7) * 71)) / 13) % 16;
      if slot < (2 + ((word + dictionary) % 8)) {
        ch = symbol(word, slot, dictionary);
      }
      state = EDGE[((state * 16) + ch) as usize];
      digest = mix(digest, OUTPUT[(state) as usize]);
      i = i + 1;
    }
    dictionary = dictionary + 1;
  }
  return digest;
}
