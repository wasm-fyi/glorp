#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut VOXELS: [i32; 13824] = [0; 13824];
static mut ACCESSIBLE: [i32; 13824] = [0; 13824];
static mut QUEUE: [i32; 13824] = [0; 13824];

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Flood-fills the air around a voxel part to distinguish exposed surfaces from sealed cavities.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut part: i32 = 0;
  while part < 24 {
    core::ptr::write_bytes((&raw mut ACCESSIBLE).cast::<u8>(), 0, (13824 * 4) as usize);
    let mut cell: i32 = 0;
    while cell < 13824 {
      let mut x: i32 = cell % 24;
      let mut y: i32 = (cell / 24) % 24;
      let mut z: i32 = cell / 576;
      let mut ax: i32 = x - 11;
      let mut ay: i32 = y - 11;
      let mut az: i32 = z - 11;
      let mut radius: i32 = ((ax * ax) + (ay * ay)) + (az * az);
      let mut shell: i32 = 0;
      if (radius >= (31 + (part % 11)) && radius < (88 + (part % 21))) {
        shell = 1;
      }
      if ((((((x * 31) + (y * 19)) + (z * 37)) + (part * 13)) % 97) < 5 && radius < 133) {
        shell = 1;
      }
      if (((x + part) % 7) == 0 && ((y + (2 * part)) % 5) == 0) {
        shell = 0;
      }
      VOXELS[(cell) as usize] = shell;
      cell = cell + 1;
    }
    let mut read_index: i32 = 0;
    let mut write_index: i32 = 1;
    ACCESSIBLE[(0) as usize] = 1;
    QUEUE[(0) as usize] = 0;
    let mut sides: i32 = 0;
    while read_index < write_index {
      cell = QUEUE[(read_index) as usize];
      let mut x: i32 = cell % 24;
      let mut y: i32 = (cell / 24) % 24;
      let mut z: i32 = cell / 576;
      let mut direction: i32 = 0;
      while direction < 6 {
        let mut neighbor: i32 = cell;
        if (direction == 0 && x > 0) {
          neighbor = cell - 1;
        } else if (direction == 1 && x < 23) {
          neighbor = cell + 1;
        } else if (direction == 2 && y > 0) {
          neighbor = cell - 24;
        } else if (direction == 3 && y < 23) {
          neighbor = cell + 24;
        } else if (direction == 4 && z > 0) {
          neighbor = cell - 576;
        } else if (direction == 5 && z < 23) {
          neighbor = cell + 576;
        }
        if VOXELS[(neighbor) as usize] == 1 {
          sides = sides + 1;
        } else if ACCESSIBLE[(neighbor) as usize] == 0 {
          ACCESSIBLE[(neighbor) as usize] = 1;
          QUEUE[(write_index) as usize] = neighbor;
          write_index = write_index + 1;
        }
        direction = direction + 1;
      }
      read_index = read_index + 1;
    }
    let mut enclosed: i32 = 0;
    cell = 0;
    while cell < 13824 {
      if (VOXELS[(cell) as usize] == 0 && ACCESSIBLE[(cell) as usize] == 0) {
        enclosed = enclosed + 1;
      }
      cell = cell + 1;
    }
    digest = mix(digest, sides);
    digest = mix(digest, write_index);
    digest = mix(digest, enclosed);
    part = part + 1;
  }
  return digest;
}
