use glam::Vec2;
use libm::{expf, sinf};

pub const NX: usize = 64;
pub const NY: usize = 64;
pub const CELLS: usize = NX * NY;
pub const DX: f32 = 4.0; // 4 m horizontal cell spacing

#[inline(always)]
pub fn idx(x: usize, y: usize) -> usize {
    y * NX + x
}

#[link(wasm_import_module = "lava_rt")]
extern "C" {
    pub fn lava_mm_reset();
    pub fn lava_store_dual(idx: i64, h: f32, temp: f32, crust: f32);
    pub fn lava_mm_thermal_digest(n: i64) -> f64;
}

pub struct VolcanicDomain {
    pub z_bed: Vec<f32>,
    pub h: Vec<f32>,
    pub h_next: Vec<f32>,
    pub temp: Vec<f32>,
    pub temp_next: Vec<f32>,
    pub crust: Vec<f32>,
    pub eta: Vec<f32>,
    pub tau_y: Vec<f32>,
    pub surf: Vec<f32>,
}

impl VolcanicDomain {
    pub fn new() -> Self {
        let mut z_bed = vec![0.0f32; CELLS];
        let mut h = vec![0.0f32; CELLS];
        let mut temp = vec![300.0f32; CELLS];
        let crust = vec![0.0f32; CELLS];

        // Construct volcanic flank: summit vent near (12, 32), incised canyon gully,
        // branching ridge obstacle at (34, 30), and sloping alluvial apron.
        let vent = Vec2::new(12.0, 32.0);
        for y in 0..NY {
            for x in 0..NX {
                let p = Vec2::new(x as f32, y as f32);
                let slope = 58.0 - 0.85 * p.x;
                // Sinuous canyon gully guiding lava channelization
                let gully_y = 32.0 + 4.5 * sinf(p.x * 0.14);
                let dy_g = p.y - gully_y;
                let canyon = -8.5 * expf(-(dy_g * dy_g) / 36.0);
                // Topographic ridge splitting the flow downstream
                let d_ridge = p - Vec2::new(36.0, 31.0);
                let ridge = 7.5 * expf(-(d_ridge.length_squared()) / 24.0);
                // Lateral containment banks
                let bank = 0.045 * (p.y - 32.0) * (p.y - 32.0);

                let id = idx(x, y);
                z_bed[id] = slope + canyon + ridge + bank;

                // Initial magma dome at summit vent
                let dv = p - vent;
                if dv.length_squared() <= 14.0 {
                    let mound = expf(-dv.length_squared() / 8.0);
                    h[id] = 3.2 * mound;
                    temp[id] = 1360.0; // Eruption basaltic magma ~1360 K
                }
            }
        }

        Self {
            z_bed,
            h,
            h_next: vec![0.0f32; CELLS],
            temp,
            temp_next: vec![300.0f32; CELLS],
            crust,
            eta: vec![1.0e3f32; CELLS],
            tau_y: vec![0.0f32; CELLS],
            surf: vec![0.0f32; CELLS],
        }
    }
}
