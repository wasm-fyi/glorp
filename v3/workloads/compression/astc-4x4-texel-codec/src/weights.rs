use glam::Vec4;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum WeightGrid {
    G4x4 = 0, // 16 weights
    G3x3 = 1, // 9 weights decimated
    G2x2 = 2, // 4 weights decimated
}

impl WeightGrid {
    pub const fn dims(self) -> (usize, usize) {
        match self {
            WeightGrid::G4x4 => (4, 4),
            WeightGrid::G3x3 => (3, 3),
            WeightGrid::G2x2 => (2, 2),
        }
    }

    pub const fn count(self) -> usize {
        let (w, h) = self.dims();
        w * h
    }
}

/// Compute ideal continuous 0..64 weights for each 4x4 texel against its partition endpoints
pub fn compute_ideal_4x4_weights(
    texels: &[[u8; 4]; 16],
    parts: &[u8; 16],
    e0_unq: &[[u8; 4]; 4],
    e1_unq: &[[u8; 4]; 4],
) -> [f32; 16] {
    let mut w = [0.0f32; 16];
    for i in 0..16 {
        let pid = parts[i] as usize;
        let p = texels[i];
        let c = Vec4::new(p[0] as f32, p[1] as f32, p[2] as f32, p[3] as f32);
        let a = Vec4::new(e0_unq[pid][0] as f32, e0_unq[pid][1] as f32, e0_unq[pid][2] as f32, e0_unq[pid][3] as f32);
        let b = Vec4::new(e1_unq[pid][0] as f32, e1_unq[pid][1] as f32, e1_unq[pid][2] as f32, e1_unq[pid][3] as f32);
        let ab = b - a;
        let d2 = ab.length_squared();
        let t = if d2 > 1e-4 { ((c - a).dot(ab) / d2).clamp(0.0, 1.0) } else { 0.0 };
        w[i] = t * 64.0;
    }
    w
}

/// Decimate ideal 4x4 weights to grid (4x4, 3x3, or 2x2) and quantize to weight_max_q
pub fn decimate_and_quantize_weights(
    ideal_4x4: &[f32; 16],
    grid: WeightGrid,
    weight_max_q: u8,
    out_q: &mut [u8; 16],
) {
    let (gw, gh) = grid.dims();
    let mq = weight_max_q as f32;
    for gy in 0..gh {
        for gx in 0..gw {
            let fy = if gh == 1 { 0.0 } else { (gy as f32) * 3.0 / ((gh - 1) as f32) };
            let fx = if gw == 1 { 0.0 } else { (gx as f32) * 3.0 / ((gw - 1) as f32) };
            let x0 = (fx as usize).min(3);
            let y0 = (fy as usize).min(3);
            let x1 = (x0 + 1).min(3);
            let y1 = (y0 + 1).min(3);
            let tx = fx - (x0 as f32);
            let ty = fy - (y0 as f32);
            let v00 = ideal_4x4[y0 * 4 + x0];
            let v10 = ideal_4x4[y0 * 4 + x1];
            let v01 = ideal_4x4[y1 * 4 + x0];
            let v11 = ideal_4x4[y1 * 4 + x1];
            let interp = (v00 * (1.0 - tx) + v10 * tx) * (1.0 - ty)
                + (v01 * (1.0 - tx) + v11 * tx) * ty;
            let q = ((interp / 64.0) * mq + 0.5).clamp(0.0, mq) as u8;
            out_q[gy * gw + gx] = q;
        }
    }
}

/// ASTC bilinear weight infill from decimated grid back to 4x4 (0..64)
pub fn infill_weights_4x4(grid: WeightGrid, grid_q: &[u8], weight_max_q: u8) -> [u32; 16] {
    let (gw, gh) = grid.dims();
    let mq = weight_max_q as u32;
    let mut out = [0u32; 16];
    for y in 0..4usize {
        for x in 0..4usize {
            let fx = (x as f32) * ((gw - 1) as f32) / 3.0;
            let fy = (y as f32) * ((gh - 1) as f32) / 3.0;
            let x0 = (fx as usize).min(gw - 1);
            let y0 = (fy as usize).min(gh - 1);
            let x1 = (x0 + 1).min(gw - 1);
            let y1 = (y0 + 1).min(gh - 1);
            let tx = fx - (x0 as f32);
            let ty = fy - (y0 as f32);

            let w00 = ((grid_q[y0 * gw + x0] as u32) * 64 + (mq >> 1)) / mq;
            let w10 = ((grid_q[y0 * gw + x1] as u32) * 64 + (mq >> 1)) / mq;
            let w01 = ((grid_q[y1 * gw + x0] as u32) * 64 + (mq >> 1)) / mq;
            let w11 = ((grid_q[y1 * gw + x1] as u32) * 64 + (mq >> 1)) / mq;

            let f = (w00 as f32 * (1.0 - tx) + w10 as f32 * tx) * (1.0 - ty)
                + (w01 as f32 * (1.0 - tx) + w11 as f32 * tx) * ty;
            out[y * 4 + x] = (f + 0.5).clamp(0.0, 64.0) as u32;
        }
    }
    out
}
