#![no_std]
#![allow(unused_mut, unused_parens)]

extern "C" {
    fn glorp_abort() -> !;
}

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    unsafe { glorp_abort() }
}

static mut COST_MATRIX: [i32; 4225] = [0; 4225];
static mut ROW_POTENTIAL: [i32; 65] = [0; 65];
static mut COL_POTENTIAL: [i32; 65] = [0; 65];
static mut ASSIGNMENT: [i32; 65] = [0; 65];
static mut PREDECESSOR: [i32; 65] = [0; 65];
static mut BEST_SLACK: [i32; 65] = [0; 65];
static mut VISITED: [i32; 65] = [0; 65];

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Solves minimum-cost device-to-dock assignment with successive shortest augmenting paths and dual potentials.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut shift_id: i32 = 0;
  while shift_id < 22 {
    let mut row: i32 = 0;
    while row <= 64 {
      ASSIGNMENT[(row) as usize] = 0;
      ROW_POTENTIAL[(row) as usize] = 0;
      COL_POTENTIAL[(row) as usize] = 0;
      let mut col: i32 = 1;
      while col <= 64 {
        let mut distance: i32 = row - col;
        let mut congestion: i32 = (((row * 19) + (col * 31)) + (shift_id * 13)) % 103;
        COST_MATRIX[((row * 65) + col) as usize] = ((distance * distance) + congestion) + (((row * col) + shift_id) % 127);
        col = col + 1;
      }
      row = row + 1;
    }
    row = 1;
    while row <= 64 {
      ASSIGNMENT[(0) as usize] = row;
      let mut cursor: i32 = 0;
      let mut col: i32 = 0;
      while col <= 64 {
        VISITED[(col) as usize] = 0;
        BEST_SLACK[(col) as usize] = 1000000;
        col = col + 1;
      }
      let mut searching: i32 = 1;
      while searching > 0 {
        VISITED[(cursor) as usize] = 1;
        let mut candidate_row: i32 = ASSIGNMENT[(cursor) as usize];
        let mut increment: i32 = 1000000;
        let mut next_cursor: i32 = 0;
        col = 1;
        while col <= 64 {
          if VISITED[(col) as usize] == 0 {
            let mut reduced: i32 = (COST_MATRIX[((candidate_row * 65) + col) as usize] - ROW_POTENTIAL[(candidate_row) as usize]) - COL_POTENTIAL[(col) as usize];
            if reduced < BEST_SLACK[(col) as usize] {
              BEST_SLACK[(col) as usize] = reduced;
              PREDECESSOR[(col) as usize] = cursor;
            }
            if BEST_SLACK[(col) as usize] < increment {
              increment = BEST_SLACK[(col) as usize];
              next_cursor = col;
            }
          }
          col = col + 1;
        }
        col = 0;
        while col <= 64 {
          if VISITED[(col) as usize] > 0 {
            let mut assigned_row: i32 = ASSIGNMENT[(col) as usize];
            ROW_POTENTIAL[(assigned_row) as usize] = ROW_POTENTIAL[(assigned_row) as usize] + increment;
            COL_POTENTIAL[(col) as usize] = COL_POTENTIAL[(col) as usize] - increment;
          } else {
            BEST_SLACK[(col) as usize] = BEST_SLACK[(col) as usize] - increment;
          }
          col = col + 1;
        }
        cursor = next_cursor;
        if ASSIGNMENT[(cursor) as usize] == 0 {
          searching = 0;
        }
      }
      while cursor > 0 {
        let mut previous_col: i32 = PREDECESSOR[(cursor) as usize];
        ASSIGNMENT[(cursor) as usize] = ASSIGNMENT[(previous_col) as usize];
        cursor = previous_col;
      }
      row = row + 1;
    }
    let mut col: i32 = 1;
    let mut total: i32 = 0;
    while col <= 64 {
      row = ASSIGNMENT[(col) as usize];
      total = total + COST_MATRIX[((row * 65) + col) as usize];
      col = col + 1;
    }
    digest = mix(digest, total);
    shift_id = shift_id + 1;
  }
  return digest;
}
