mod cdef;
mod obu;
mod wiener;

use crate::cdef::apply_cdef_plane;
use crate::obu::{
    encode_avif_obu_stream, parse_avif_obu_stream, synthesize_clean_and_ringing_frames, HEIGHT, N_PX,
    WIDTH,
};
use crate::wiener::apply_wiener_plane;
use libm::log10f;
use xxhash_rust::xxh3::xxh3_64;

fn compute_psnr_u8(clean: &[u8], test: &[u8]) -> f32 {
    let mut sse = 0u64;
    for i in 0..clean.len() {
        let d = (clean[i] as i32) - (test[i] as i32);
        sse += (d * d) as u64;
    }
    let mse = (sse as f32) / (clean.len() as f32);
    if mse <= 1.0e-9 {
        99.0
    } else {
        10.0 * log10f((255.0 * 255.0) / mse)
    }
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    // 1. Synthesize clean reference frame & artifacted pre-loop-filter reconstructed frame
    let (clean, noisy) = synthesize_clean_and_ringing_frames();

    // 2. Encode & parse real AV1/AVIF OBU bitstream headers (Sequence, Frame, TileGroup)
    let obu_stream = encode_avif_obu_stream(&noisy);
    let mut crc_hasher = crc32fast::Hasher::new();
    crc_hasher.update(&obu_stream);
    let obu_crc = crc_hasher.finalize();

    let (seq, fh, recon) = match parse_avif_obu_stream(&obu_stream) {
        Some(parsed) => parsed,
        None => return 0xDEAD_0001,
    };

    if !seq.enable_cdef || !seq.enable_restoration || fh.width != WIDTH || fh.height != HEIGHT {
        return 0xDEAD_0002;
    }

    // 3. Stage A: AV1 8-direction CDEF deringing filter across Y, Cb, Cr
    let (cdef_y, dir_hist_y) = apply_cdef_plane(
        &recon.y,
        WIDTH,
        HEIGHT,
        &fh.cdef.y_pri_strength,
        &fh.cdef.y_sec_strength,
        fh.cdef.damping,
    );
    let (cdef_cb, _dir_cb) = apply_cdef_plane(
        &recon.cb,
        WIDTH,
        HEIGHT,
        &fh.cdef.uv_pri_strength,
        &fh.cdef.uv_sec_strength,
        fh.cdef.damping,
    );
    let (cdef_cr, _dir_cr) = apply_cdef_plane(
        &recon.cr,
        WIDTH,
        HEIGHT,
        &fh.cdef.uv_pri_strength,
        &fh.cdef.uv_sec_strength,
        fh.cdef.damping,
    );

    // 4. Stage B: AV1 Loop Restoration separable 7-tap Wiener filter via relaxed-SIMD
    let (rest_y, taps_y) = apply_wiener_plane(&clean.y, &cdef_y, WIDTH, HEIGHT, fh.wiener.unit_size, fh.wiener.y_taps);
    let (rest_cb, taps_cb) = apply_wiener_plane(&clean.cb, &cdef_cb, WIDTH, HEIGHT, fh.wiener.unit_size, fh.wiener.uv_taps);
    let (rest_cr, _taps_cr) = apply_wiener_plane(&clean.cr, &cdef_cr, WIDTH, HEIGHT, fh.wiener.unit_size, fh.wiener.uv_taps);

    // 5. Objective quality invariant: CDEF + Wiener restoration must improve PSNR over noisy input
    let psnr_noisy = compute_psnr_u8(&clean.y, &recon.y);
    let psnr_cdef = compute_psnr_u8(&clean.y, &cdef_y);
    let psnr_rest = compute_psnr_u8(&clean.y, &rest_y);

    if !(psnr_cdef > psnr_noisy + 0.3 && psnr_rest > psnr_cdef) {
        let p0 = (psnr_noisy * 100.0) as u64;
        let p1 = (psnr_cdef * 100.0) as u64;
        let p2 = (psnr_rest * 100.0) as u64;
        return 0xDEAD_0000_0000_0000 | ((p0 & 0xFFFF) << 32) | ((p1 & 0xFFFF) << 16) | (p2 & 0xFFFF);
    }

    // 6. Hash restored planes, OBU CRC32, CDEF direction histogram, and Wiener taps via XXH3-64
    let hy = xxh3_64(&rest_y);
    let hcb = xxh3_64(&rest_cb);
    let hcr = xxh3_64(&rest_cr);

    let mut summary = Vec::with_capacity(128);
    summary.extend_from_slice(&hy.to_le_bytes());
    summary.extend_from_slice(&hcb.to_le_bytes());
    summary.extend_from_slice(&hcr.to_le_bytes());
    summary.extend_from_slice(&obu_crc.to_le_bytes());
    summary.extend_from_slice(&(N_PX as u32).to_le_bytes());
    for d in dir_hist_y {
        summary.extend_from_slice(&d.to_le_bytes());
    }
    for t in taps_y.iter().chain(taps_cb.iter()) {
        for v in t {
            summary.extend_from_slice(&v.to_le_bytes());
        }
    }
    summary.extend_from_slice(&((psnr_rest * 1000.0) as u32).to_le_bytes());

    xxh3_64(&summary)
}
