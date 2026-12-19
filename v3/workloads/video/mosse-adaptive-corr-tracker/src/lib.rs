mod fft2d;
mod mosse;
mod scene;

use fft2d::Fft2D;
use mosse::MosseTracker;
use scene::{synth_frame, NUM_FRAMES, VIDEO_PIXELS};
use xxhash_rust::xxh64::xxh64;

#[inline]
fn fnv_u64(h: u64, v: u64) -> u64 {
    (h ^ v).wrapping_mul(1099511628211)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut fft = Fft2D::new();
    let mut frame = vec![0.0f32; VIDEO_PIXELS];
    let frame_arr: &mut [f32; VIDEO_PIXELS] = (&mut frame[..]).try_into().unwrap();

    let (gt1_0, gt2_0) = synth_frame(0, frame_arr);
    let mut tr1 = MosseTracker::init(&mut fft, frame_arr, gt1_0.0, gt1_0.1);
    let mut tr2 = MosseTracker::init(&mut fft, frame_arr, gt2_0.0, gt2_0.1);

    let mut digest = 14695981039346656037u64;
    let mut err_sum = 0.0f32;

    for f in 1..NUM_FRAMES {
        let (gt1, gt2) = synth_frame(f, frame_arr);
        let (x1, y1, psr1) = tr1.update(&mut fft, frame_arr);
        let (x2, y2, psr2) = tr2.update(&mut fft, frame_arr);

        let e1 = libm::hypotf(x1 - gt1.0, y1 - gt1.1);
        let e2 = libm::hypotf(x2 - gt2.0, y2 - gt2.1);
        err_sum += e1 + e2;

        let q1 = (((x1 * 16.0) as i32 as u32) << 16) ^ ((y1 * 16.0) as i32 as u32);
        let q2 = (((x2 * 16.0) as i32 as u32) << 16) ^ ((y2 * 16.0) as i32 as u32);
        digest = fnv_u64(digest, ((q1 as u64) << 32) | (q2 as u64));
        digest = fnv_u64(digest, ((psr1 * 100.0) as u64) ^ (((psr2 * 100.0) as u64) << 24));
    }

    let resp_bytes1: &[u8] = unsafe {
        core::slice::from_raw_parts(
            tr1.resp_real.as_ptr() as *const u8,
            core::mem::size_of_val(&tr1.resp_real),
        )
    };
    let resp_bytes2: &[u8] = unsafe {
        core::slice::from_raw_parts(
            tr2.resp_real.as_ptr() as *const u8,
            core::mem::size_of_val(&tr2.resp_real),
        )
    };
    digest = fnv_u64(digest, xxh64(resp_bytes1, 0x4d4f5331));
    digest = fnv_u64(digest, xxh64(resp_bytes2, 0x4d4f5332));
    digest = fnv_u64(digest, (err_sum * 1000.0) as u64);
    digest
}
