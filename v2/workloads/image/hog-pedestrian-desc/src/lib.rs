#![no_std]

mod hog;
mod scene;

use core::panic::PanicInfo;
use core::ptr::addr_of_mut;
use hog::{DESC_LEN, HogWorkspace};
use scene::PIXELS;
use xxhash_rust::xxh3::xxh3_64;

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    loop {}
}

static mut FRAME: [f32; PIXELS] = [0.0; PIXELS];
static mut WORKSPACE: HogWorkspace = HogWorkspace::new();
static mut QUANT_DESC: [i32; DESC_LEN] = [0; DESC_LEN];

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    unsafe {
        let frame = &mut *addr_of_mut!(FRAME);
        let ws = &mut *addr_of_mut!(WORKSPACE);
        let qdesc = &mut *addr_of_mut!(QUANT_DESC);

        let mut acc: u64 = 0x9E37_79B9_7F4A_7C15;

        for variant in 0u32..4 {
            scene::synthesize_pedestrian_frame(frame, variant);
            hog::compute_gradients_simd(frame, ws);
            hog::compute_orientation_bins(ws);
            hog::accumulate_cells(ws);
            hog::normalize_blocks_l2_hys_simd(ws);
            let svm_score = hog::score_and_quantize_simd(ws, qdesc);

            let bytes = core::slice::from_raw_parts(qdesc.as_ptr() as *const u8, DESC_LEN * 4);
            let h = xxh3_64(bytes);
            let score_q = (svm_score * 10000.0) as i32 as u32 as u64;
            acc = acc.rotate_left(13) ^ h ^ (score_q.wrapping_mul(0xBF58_476D_1CE4_E5B9));
        }

        acc
    }
}
