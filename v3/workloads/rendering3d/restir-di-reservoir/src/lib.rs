mod brdf;
mod bvh;
mod gbuffer;
mod reservoir;
mod scene;

use crate::brdf::aces_tonemap;
use crate::bvh::Bvh;
use crate::gbuffer::{render_gbuffer, Camera, GBufferPixel};
use crate::reservoir::{
    initial_ris_pass, shade_reservoirs, spatial_reuse_pass, temporal_reuse_pass, Reservoir,
};
use crate::scene::Scene;
use glam::Vec3;
use rand_chacha::rand_core::SeedableRng;
use rand_chacha::ChaCha8Rng;
use xxhash_rust::xxh64::xxh64;

const WIDTH: usize = 48;
const HEIGHT: usize = 36;
const FRAMES: usize = 4;

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut rng = ChaCha8Rng::seed_from_u64(0x5245_5354_4952_4449); // "RESTIRDI"

    let mut prev_cam: Option<Camera> = None;
    let mut prev_gbuf: Option<Vec<GBufferPixel>> = None;
    let mut prev_res: Option<Vec<Reservoir>> = None;

    let mut accum_hdr = vec![Vec3::ZERO; WIDTH * HEIGHT];
    let mut total_shadow_rays: u64 = 0;
    let mut total_m_sum: u64 = 0;

    for frame in 0..FRAMES {
        let scene = Scene::build(frame);
        let bvh = Bvh::build(&scene.triangles);
        let cam = Camera::for_frame(frame, WIDTH, HEIGHT);

        // 1. Primary ray G-Buffer + motion vector reprojection pass
        let gbuf = render_gbuffer(&scene, &bvh, &cam, prev_cam.as_ref(), WIDTH, HEIGHT);

        // 2. Initial RIS (M=16 via Alias Table + 4-wide relaxed-SIMD target PDF) + Visibility pass
        let (mut res, init_rays) = initial_ris_pass(&scene, &bvh, &gbuf, &mut rng);
        total_shadow_rays += init_rays;

        // 3. Temporal reprojection reuse pass (frames 1..FRAMES)
        if let (Some(pr), Some(pg)) = (prev_res.as_ref(), prev_gbuf.as_ref()) {
            res = temporal_reuse_pass(&res, pr, &gbuf, pg, WIDTH, HEIGHT, &mut rng);
        }

        // 4. Spatial reuse passes (2 iterations with shrinking radius + visibility checks)
        let (res_s1, sr1) = spatial_reuse_pass(&res, &gbuf, &bvh, WIDTH, HEIGHT, 9.0, 5, &mut rng);
        let (res_s2, sr2) = spatial_reuse_pass(&res_s1, &gbuf, &bvh, WIDTH, HEIGHT, 5.0, 4, &mut rng);
        total_shadow_rays += sr1 + sr2;

        // 5. Final direct illumination shading
        let hdr = shade_reservoirs(&res_s2, &gbuf);
        for (dst, &src) in accum_hdr.iter_mut().zip(hdr.iter()) {
            *dst += src;
        }
        for r in &res_s2 {
            if r.valid {
                total_m_sum += (r.m as u64) ^ ((r.sample.light_idx as u64) << 16);
            }
        }

        prev_cam = Some(cam);
        prev_gbuf = Some(gbuf);
        prev_res = Some(res_s2);
    }

    // Tone-map accumulated radiance & serialize quantized sRGB + reservoir telemetry for XXH64
    let inv_frames = 1.0 / (FRAMES as f32);
    let mut digest_buf = Vec::with_capacity(WIDTH * HEIGHT * 3 + 16);
    for &c in &accum_hdr {
        let mapped = aces_tonemap(c * inv_frames);
        let r = (mapped.x * 255.0).round().clamp(0.0, 255.0) as u8;
        let g = (mapped.y * 255.0).round().clamp(0.0, 255.0) as u8;
        let b = (mapped.z * 255.0).round().clamp(0.0, 255.0) as u8;
        digest_buf.push(r);
        digest_buf.push(g);
        digest_buf.push(b);
    }
    digest_buf.extend_from_slice(&total_shadow_rays.to_le_bytes());
    digest_buf.extend_from_slice(&total_m_sum.to_le_bytes());

    xxh64(&digest_buf, 0x9E37_79B9_7F4A_7C15)
}
