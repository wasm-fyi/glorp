pub const HASH_SIZE: usize = 1024;
pub const HASH_MASK: usize = HASH_SIZE - 1;

pub struct SpatialHash {
    pub cell_head: [i32; HASH_SIZE],
    pub next_p: [i32; super::pcisph::NUM_PARTICLES],
}

impl SpatialHash {
    pub const fn new() -> Self {
        Self {
            cell_head: [-1; HASH_SIZE],
            next_p: [-1; super::pcisph::NUM_PARTICLES],
        }
    }

    #[inline(always)]
    pub fn cell_coord(v: f32, inv_h: f32) -> i32 {
        libm::floorf(v * inv_h) as i32
    }

    #[inline(always)]
    pub fn hash_cell(cx: i32, cy: i32, cz: i32) -> usize {
        let hx = (cx.wrapping_mul(73856093)) as u32;
        let hy = (cy.wrapping_mul(19349663)) as u32;
        let hz = (cz.wrapping_mul(83492791)) as u32;
        ((hx ^ hy ^ hz) as usize) & HASH_MASK
    }

    pub fn build(&mut self, px: &[f32], py: &[f32], pz: &[f32], inv_h: f32) {
        self.cell_head.fill(-1);
        for i in 0..px.len() {
            let cx = Self::cell_coord(px[i], inv_h);
            let cy = Self::cell_coord(py[i], inv_h);
            let cz = Self::cell_coord(pz[i], inv_h);
            let h = Self::hash_cell(cx, cy, cz);
            self.next_p[i] = self.cell_head[h];
            self.cell_head[h] = i as i32;
        }
    }
}
