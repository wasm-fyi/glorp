#![no_std]

extern crate alloc;

mod alloc_bump;
mod diamond;
mod frame;

use alloc::vec::Vec;
use core::panic::PanicInfo;
use xxhash_rust::xxh3::xxh3_64;

use crate::diamond::DiamondEstimator;
use crate::frame::{synthesize_frame_pair, MB_W};

extern "C" {
    fn glorp_abort() -> !;
}

#[inline(always)]
fn trap() -> ! { unsafe { glorp_abort() } }

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    trap()
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    alloc_bump::reset_heap();

    let mut estimator = DiamondEstimator::new();
    let mut ser = Vec::with_capacity(8192);

    let scenarios: [(i32, i32, i32, i32); 6] = [
        (5, -3, -7, 4),
        (-8, 4, 9, -5),
        (11, 6, -12, -4),
        (-13, -7, 10, 6),
        (7, 9, -8, -8),
        (-4, -10, 6, 9),
    ];

    for (idx, &(pan_x, pan_y, obj_vx, obj_vy)) in scenarios.iter().enumerate() {
        let pair = synthesize_frame_pair(
            pan_x,
            pan_y,
            obj_vx,
            obj_vy,
            0x9E3779B9u32.wrapping_add(idx as u32 * 1013),
        );
        let (mvs, zero_sad, est_sad) = estimator.estimate_frame(&pair);

        // Motion estimation must substantially reduce residual SAD vs (0, 0)
        if est_sad * 3 >= zero_sad {
            return 0xDEAD0001u64 | (idx as u64);
        }

        // Interior background MB (mx=16, my=8) should recover true camera pan (pan_x, pan_y)
        let bg_mv = mvs[8 * MB_W + 16];
        if (bg_mv.x as i32 - pan_x).abs() > 1 || (bg_mv.y as i32 - pan_y).abs() > 1 {
            return 0xDEAD0010u64 | (idx as u64);
        }

        ser.extend_from_slice(&zero_sad.to_le_bytes());
        ser.extend_from_slice(&est_sad.to_le_bytes());
        for mv in &mvs {
            ser.extend_from_slice(&mv.x.to_le_bytes());
            ser.extend_from_slice(&mv.y.to_le_bytes());
            ser.extend_from_slice(&mv.sad.to_le_bytes());
        }
    }

    xxh3_64(&ser)
}
