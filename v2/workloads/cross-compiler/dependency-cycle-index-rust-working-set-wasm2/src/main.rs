#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut INPUTS: [i32; 2048] = [0; 2048];
static mut REV_START: [i32; 513] = [0; 513];
static mut REVERSE_NEXT: [i32; 513] = [0; 513];
static mut REVERSE_EDGE: [i32; 2048] = [0; 2048];
static mut VISITED: [i32; 512] = [0; 512];
static mut COMPONENT_LABEL: [i32; 512] = [0; 512];
static mut VERTEX_STACK: [i32; 512] = [0; 512];
static mut EDGE_STACK: [i32; 512] = [0; 512];
static mut FINISH_ORDER: [i32; 512] = [0; 512];

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Finds strongly connected package dependency groups using iterative post-order traversal and a compressed transpose.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut repository: i32 = 0;
  while repository < 24 {
    let mut vertex: i32 = 0;
    while vertex <= 512 {
      REV_START[(vertex) as usize] = 0;
      vertex = vertex + 1;
    }
    core::ptr::write_bytes((&raw mut VISITED).cast::<u8>(), 0, (512 * 4) as usize);
    core::ptr::write_bytes((&raw mut COMPONENT_LABEL).cast::<u8>(), 0, (512 * 4) as usize);
    vertex = 0;
    while vertex < 512 {
      let mut j: i32 = 0;
      while j < 4 {
        let mut target: i32 = ((vertex / 32) * 32) + ((((vertex * (j + 3)) + (j * 17)) + (repository * 11)) % 32);
        if (j == 3 && vertex < 480 && ((vertex + repository) % 19) == 0) {
          target = target + 32;
        }
        INPUTS[((vertex * 4) + j) as usize] = target;
        REV_START[(target + 1) as usize] = REV_START[(target + 1) as usize] + 1;
        j = j + 1;
      }
      vertex = vertex + 1;
    }
    vertex = 0;
    while vertex < 512 {
      REV_START[(vertex + 1) as usize] = REV_START[(vertex + 1) as usize] + REV_START[(vertex) as usize];
      REVERSE_NEXT[(vertex) as usize] = REV_START[(vertex) as usize];
      vertex = vertex + 1;
    }
    let mut edge: i32 = 0;
    while edge < 2048 {
      let mut target: i32 = INPUTS[(edge) as usize];
      let mut slot: i32 = REVERSE_NEXT[(target) as usize];
      REVERSE_EDGE[(slot) as usize] = edge / 4;
      REVERSE_NEXT[(target) as usize] = slot + 1;
      edge = edge + 1;
    }
    let mut finished: i32 = 0;
    let mut root: i32 = 0;
    while root < 512 {
      if VISITED[(root) as usize] == 0 {
        VISITED[(root) as usize] = 1;
        VERTEX_STACK[(0) as usize] = root;
        EDGE_STACK[(0) as usize] = 0;
        let mut depth: i32 = 1;
        while depth > 0 {
          vertex = VERTEX_STACK[(depth - 1) as usize];
          let mut probe: i32 = EDGE_STACK[(depth - 1) as usize];
          if probe == 4 {
            FINISH_ORDER[(finished) as usize] = vertex;
            finished = finished + 1;
            depth = depth - 1;
          } else {
            EDGE_STACK[(depth - 1) as usize] = probe + 1;
            let mut target: i32 = INPUTS[((vertex * 4) + probe) as usize];
            if VISITED[(target) as usize] == 0 {
              VISITED[(target) as usize] = 1;
              VERTEX_STACK[(depth) as usize] = target;
              EDGE_STACK[(depth) as usize] = 0;
              depth = depth + 1;
            }
          }
        }
      }
      root = root + 1;
    }
    let mut group: i32 = 1;
    while finished > 0 {
      finished = finished - 1;
      root = FINISH_ORDER[(finished) as usize];
      if COMPONENT_LABEL[(root) as usize] == 0 {
        COMPONENT_LABEL[(root) as usize] = group;
        VERTEX_STACK[(0) as usize] = root;
        let mut depth: i32 = 1;
        let mut size: i32 = 0;
        let mut smallest: i32 = root;
        while depth > 0 {
          depth = depth - 1;
          vertex = VERTEX_STACK[(depth) as usize];
          size = size + 1;
          if vertex < smallest {
            smallest = vertex;
          }
          edge = REV_START[(vertex) as usize];
          let mut limit: i32 = REV_START[(vertex + 1) as usize];
          while edge < limit {
            let mut target: i32 = REVERSE_EDGE[(edge) as usize];
            if COMPONENT_LABEL[(target) as usize] == 0 {
              COMPONENT_LABEL[(target) as usize] = group;
              VERTEX_STACK[(depth) as usize] = target;
              depth = depth + 1;
            }
            edge = edge + 1;
          }
        }
        COMPONENT_LABEL[(smallest) as usize] = 512 + (size * 1024);
        group = group + 1;
      }
    }
    vertex = 0;
    while vertex < 512 {
      if COMPONENT_LABEL[(vertex) as usize] > 512 {
        let mut encoded: i32 = COMPONENT_LABEL[(vertex) as usize];
        digest = mix(digest, vertex);
        digest = mix(digest, (encoded / 1024));
      }
      vertex = vertex + 1;
    }
    repository = repository + 1;
  }
  return digest;
}
