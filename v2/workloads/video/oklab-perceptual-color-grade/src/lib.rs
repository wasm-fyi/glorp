mod oklab_simd;

use glam::Mat3;
use oklab_simd::{grade_chunk_4_simd, GradeParams};
use xxhash_rust::xxh3::xxh3_64;

const W: usize = 128;
const H: usize = 96;
const PIXELS: usize = W * H;

#[inline]
fn srgb_encode(linear: f32) -> u8 {
    let c = linear.clamp(0.0, 1.0);
    let s = if c <= 0.0031308 {
        12.92 * c
    } else {
        1.055 * libm::powf(c, 1.0 / 2.4) - 0.055
    };
    let v = libm::roundf(s * 255.0) as i32;
    v.clamp(0, 255) as u8
}

#[inline]
fn srgb_decode(v: f32) -> f32 {
    let c = v.clamp(0.0, 1.0);
    if c <= 0.04045 {
        c / 12.92
    } else {
        libm::powf((c + 0.055) / 1.055, 2.4)
    }
}

fn synthesize_frame(r: &mut [f32; PIXELS], g: &mut [f32; PIXELS], b: &mut [f32; PIXELS]) {
    for y in 0..H {
        let fy = (y as f32) / (H as f32);
        for x in 0..W {
            let fx = (x as f32) / (W as f32);
            let idx = y * W + x;

            // Deep saturated blue sky gradient + warm skin/sunset highlights + foliage greens
            let wave = 0.5 + 0.5 * libm::sinf(fx * 9.5 + fy * 4.2);
            let ring_d = libm::hypotf(fx - 0.35, fy - 0.52);
            let ring = 0.5 + 0.5 * libm::cosf(ring_d * 22.0);

            let sr = (0.12 + 0.72 * fx * (1.0 - fy * 0.4) + 0.14 * ring).clamp(0.0, 1.0);
            let sg = (0.18 + 0.58 * fy + 0.22 * wave * (1.0 - fx)).clamp(0.0, 1.0);
            let sb = (0.86 * (1.0 - fx * 0.65) + 0.18 * (1.0 - fy) + 0.12 * ring).clamp(0.0, 1.0);

            r[idx] = srgb_decode(sr);
            g[idx] = srgb_decode(sg);
            b[idx] = srgb_decode(sb);
        }
    }
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut src_r = vec![0.0f32; PIXELS];
    let mut src_g = vec![0.0f32; PIXELS];
    let mut src_b = vec![0.0f32; PIXELS];

    let mut work_r = vec![0.0f32; PIXELS];
    let mut work_g = vec![0.0f32; PIXELS];
    let mut work_b = vec![0.0f32; PIXELS];

    let mut out_r = vec![0.0f32; PIXELS];
    let mut out_g = vec![0.0f32; PIXELS];
    let mut out_b = vec![0.0f32; PIXELS];
    let mut rgba_out = vec![0u8; PIXELS * 4];

    let src_r_arr: &mut [f32; PIXELS] = src_r.as_mut_slice().try_into().unwrap();
    let src_g_arr: &mut [f32; PIXELS] = src_g.as_mut_slice().try_into().unwrap();
    let src_b_arr: &mut [f32; PIXELS] = src_b.as_mut_slice().try_into().unwrap();
    synthesize_frame(src_r_arr, src_g_arr, src_b_arr);

    // Build perceptual color grading transform via glam Mat3 color-wheel matrix
    let hue_rad = 0.14f32;
    let rot = Mat3::from_rotation_z(hue_rad);
    let _axis_check = rot.x_axis;

    let passes = [
        GradeParams {
            contrast: 1.18,
            pivot: 0.58,
            vibrance: 0.28,
            saturation: 1.24,
            cos_hue: libm::cosf(hue_rad),
            sin_hue: libm::sinf(hue_rad),
            shadow_ab: [-0.014, -0.022],
            midtone_ab: [0.008, 0.012],
            highlight_ab: [0.016, 0.018],
        },
        GradeParams {
            contrast: 1.08,
            pivot: 0.55,
            vibrance: 0.18,
            saturation: 1.15,
            cos_hue: libm::cosf(-0.09),
            sin_hue: libm::sinf(-0.09),
            shadow_ab: [0.010, -0.012],
            midtone_ab: [-0.006, 0.009],
            highlight_ab: [0.012, -0.008],
        },
    ];

    let mut hash: u64 = 14695981039346656037;

    for (pass_idx, params) in passes.iter().enumerate() {
        // Exercise bulk-memory copy from source buffer into working staging planes
        work_r.copy_from_slice(&src_r);
        work_g.copy_from_slice(&src_g);
        work_b.copy_from_slice(&src_b);

        for i in (0..PIXELS).step_by(4) {
            let r4: &[f32; 4] = work_r[i..i + 4].try_into().unwrap();
            let g4: &[f32; 4] = work_g[i..i + 4].try_into().unwrap();
            let b4: &[f32; 4] = work_b[i..i + 4].try_into().unwrap();
            let ro4: &mut [f32; 4] = (&mut out_r[i..i + 4]).try_into().unwrap();
            let go4: &mut [f32; 4] = (&mut out_g[i..i + 4]).try_into().unwrap();
            let bo4: &mut [f32; 4] = (&mut out_b[i..i + 4]).try_into().unwrap();

            grade_chunk_4_simd(r4, g4, b4, ro4, go4, bo4, params);
        }

        for i in 0..PIXELS {
            rgba_out[i * 4 + 0] = srgb_encode(out_r[i]);
            rgba_out[i * 4 + 1] = srgb_encode(out_g[i]);
            rgba_out[i * 4 + 2] = srgb_encode(out_b[i]);
            rgba_out[i * 4 + 3] = 255;
        }

        let h = xxh3_64(&rgba_out) ^ ((pass_idx as u64 + 1) * 0x9e3779b97f4a7c15);
        hash ^= h;
        hash = hash.wrapping_mul(1099511628211);
    }

    hash
}
