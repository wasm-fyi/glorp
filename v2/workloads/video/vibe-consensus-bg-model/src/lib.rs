#![no_std]
extern crate alloc;

mod arena;
mod rng;
mod scene;
mod vibe;

use core::panic::PanicInfo;
use rng::Xorshift64;
use scene::{generate_frame, FrameRgb};
use vibe::VibeModel;
use xxhash_rust::xxh3::xxh3_64;

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    arena::reset_arena();

    let mut scene_rng = Xorshift64::new(0x2026_1218_5649_4245);
    let mut vibe_rng = Xorshift64::new(0xA5A5_5A5A_F00D_CAFE);

    let mut frame = FrameRgb::new();
    let mut model = VibeModel::new();

    generate_frame(0, &mut scene_rng, &mut frame);
    model.initialize(&frame, &mut vibe_rng);

    let mut digest_acc = 0x517C_C1B7_2722_0A95u64;
    let mut meta_buf = [0u8; 24];

    for fi in 1..=24 {
        generate_frame(fi, &mut scene_rng, &mut frame);
        let stats = model.process_frame(&frame, &mut vibe_rng);

        let mask_hash = xxh3_64(&model.filtered_mask);
        meta_buf[0..8].copy_from_slice(&mask_hash.to_le_bytes());
        meta_buf[8..12].copy_from_slice(&stats.fg_pixels.to_le_bytes());
        meta_buf[12..14].copy_from_slice(&stats.bbox_x0.to_le_bytes());
        meta_buf[14..16].copy_from_slice(&stats.bbox_y0.to_le_bytes());
        meta_buf[16..18].copy_from_slice(&stats.bbox_x1.to_le_bytes());
        meta_buf[18..20].copy_from_slice(&stats.bbox_y1.to_le_bytes());
        meta_buf[20..22].copy_from_slice(&(stats.centroid_x as u16).to_le_bytes());
        meta_buf[22..24].copy_from_slice(&(stats.centroid_y as u16).to_le_bytes());

        digest_acc = xxh3_64(&meta_buf) ^ digest_acc.rotate_left(13).wrapping_mul(0x9E37_79B9_7F4A_7C15);
    }

    digest_acc
}
