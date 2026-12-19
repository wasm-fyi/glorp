use glam::Vec4;

#[derive(Clone, Copy)]
pub struct RgbaEndpoints {
    pub e0: [u8; 4],
    pub e1: [u8; 4],
}

#[inline]
pub fn quantize_unorm8(v: u8, max_q: u8) -> u8 {
    let m = max_q as u32;
    (((v as u32) * m + 127) / 255).min(m) as u8
}

#[inline]
pub fn unquantize_unorm8(q: u8, max_q: u8) -> u8 {
    let m = max_q as u32;
    if m == 0 {
        return 0;
    }
    (((q as u32) * 255 + (m >> 1)) / m).min(255) as u8
}

/// Fit optimal LDR RGBA endpoint pair for a partition's texels using principal axis projection
pub fn fit_partition_endpoints(
    texels: &[[u8; 4]; 16],
    parts: &[u8; 16],
    part_id: u8,
    max_q: u8,
) -> RgbaEndpoints {
    let mut mean = Vec4::ZERO;
    let mut count = 0.0f32;
    for i in 0..16 {
        if parts[i] == part_id {
            let p = texels[i];
            mean += Vec4::new(p[0] as f32, p[1] as f32, p[2] as f32, p[3] as f32);
            count += 1.0;
        }
    }
    if count == 0.0 {
        return RgbaEndpoints {
            e0: [0, 0, 0, max_q],
            e1: [max_q, max_q, max_q, max_q],
        };
    }
    mean /= count;

    // Power-iteration dominant axis of covariance
    let mut axis = Vec4::new(1.0, 1.0, 1.0, 0.25).normalize();
    for _ in 0..3 {
        let mut cov_dir = Vec4::ZERO;
        for i in 0..16 {
            if parts[i] == part_id {
                let p = texels[i];
                let d = Vec4::new(p[0] as f32, p[1] as f32, p[2] as f32, p[3] as f32) - mean;
                cov_dir += d * d.dot(axis);
            }
        }
        let len = cov_dir.length();
        if len > 1e-4 {
            axis = cov_dir / len;
        }
    }

    let mut t_min = f32::INFINITY;
    let mut t_max = f32::NEG_INFINITY;
    for i in 0..16 {
        if parts[i] == part_id {
            let p = texels[i];
            let d = Vec4::new(p[0] as f32, p[1] as f32, p[2] as f32, p[3] as f32) - mean;
            let t = d.dot(axis);
            if t < t_min { t_min = t; }
            if t > t_max { t_max = t; }
        }
    }

    let c0 = (mean + axis * t_min).clamp(Vec4::ZERO, Vec4::splat(255.0));
    let c1 = (mean + axis * t_max).clamp(Vec4::ZERO, Vec4::splat(255.0));

    RgbaEndpoints {
        e0: [
            quantize_unorm8(c0.x as u8, max_q),
            quantize_unorm8(c0.y as u8, max_q),
            quantize_unorm8(c0.z as u8, max_q),
            quantize_unorm8(c0.w as u8, max_q),
        ],
        e1: [
            quantize_unorm8(c1.x as u8, max_q),
            quantize_unorm8(c1.y as u8, max_q),
            quantize_unorm8(c1.z as u8, max_q),
            quantize_unorm8(c1.w as u8, max_q),
        ],
    }
}
