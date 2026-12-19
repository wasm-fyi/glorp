use crate::terrain::{CELLS, GRID_H, GRID_W};

const DT: f64 = 0.03;
const PIPE_AREA: f64 = 0.45;
const GRAVITY: f64 = 9.81;
const PIPE_LEN: f64 = 1.0;
const CELL_AREA: f64 = 1.0;
const FLUX_DAMP: f64 = 0.985;

pub struct PipeGrid {
    pub terrain: [f64; CELLS],
    pub depth: [f64; CELLS],
    pub depth_next: [f64; CELLS],
    pub f_left: [f64; CELLS],
    pub f_right: [f64; CELLS],
    pub f_top: [f64; CELLS],
    pub f_bottom: [f64; CELLS],
    pub u: [f64; CELLS],
    pub v: [f64; CELLS],
}

impl PipeGrid {
    pub const fn new() -> Self {
        Self {
            terrain: [0.0; CELLS],
            depth: [0.0; CELLS],
            depth_next: [0.0; CELLS],
            f_left: [0.0; CELLS],
            f_right: [0.0; CELLS],
            f_top: [0.0; CELLS],
            f_bottom: [0.0; CELLS],
            u: [0.0; CELLS],
            v: [0.0; CELLS],
        }
    }

    pub fn reset(&mut self) {
        crate::terrain::build_terrain(&mut self.terrain);
        for i in 0..CELLS {
            self.depth[i] = 0.0;
            self.depth_next[i] = 0.0;
            self.f_left[i] = 0.0;
            self.f_right[i] = 0.0;
            self.f_top[i] = 0.0;
            self.f_bottom[i] = 0.0;
            self.u[i] = 0.0;
            self.v[i] = 0.0;
        }
    }

    /// Injects deterministic rainfall and headwater spring inflow, returning total added volume.
    pub fn apply_inflow(&mut self, step: usize) -> f64 {
        let mut injected = 0.0;
        if step < 90 {
            // Headwater spring pool near (x=48, y=14)
            for dy in 0..7 {
                for dx in 0..7 {
                    let x = 44 + dx;
                    let y = 10 + dy;
                    let idx = y * GRID_W + x;
                    let add = 0.045;
                    self.depth[idx] += add;
                    injected += add * CELL_AREA;
                }
            }
            // Broad storm rainfall band across upper watershed
            if (step & 1) == 0 {
                for y in 6..42 {
                    for x in 12..84 {
                        if ((x * 17 + y * 31 + step) & 7) == 0 {
                            let idx = y * GRID_W + x;
                            let rain = 0.006;
                            self.depth[idx] += rain;
                            injected += rain * CELL_AREA;
                        }
                    }
                }
            }
        }
        injected
    }

    /// Executes one O'Brien-Hodgins virtual-pipe shallow water timestep.
    pub fn step(&mut self) {
        let flux_coeff = DT * PIPE_AREA * (GRAVITY / PIPE_LEN);

        // 1. Update 4-directional virtual pipe outflow fluxes & apply volume-conserving K-scaling
        for y in 0..GRID_H {
            for x in 0..GRID_W {
                let i = y * GRID_W + x;
                let d_here = self.depth[i];
                if d_here <= 1.0e-12 {
                    self.f_left[i] = 0.0;
                    self.f_right[i] = 0.0;
                    self.f_top[i] = 0.0;
                    self.f_bottom[i] = 0.0;
                    continue;
                }

                let h_here = self.terrain[i] + d_here;

                let mut fl = if x > 0 {
                    let dh = h_here - (self.terrain[i - 1] + self.depth[i - 1]);
                    let val = FLUX_DAMP * self.f_left[i] + flux_coeff * dh;
                    if val > 0.0 { val } else { 0.0 }
                } else {
                    0.0
                };

                let mut fr = if x + 1 < GRID_W {
                    let dh = h_here - (self.terrain[i + 1] + self.depth[i + 1]);
                    let val = FLUX_DAMP * self.f_right[i] + flux_coeff * dh;
                    if val > 0.0 { val } else { 0.0 }
                } else {
                    0.0
                };

                let mut ft = if y > 0 {
                    let ni = i - GRID_W;
                    let dh = h_here - (self.terrain[ni] + self.depth[ni]);
                    let val = FLUX_DAMP * self.f_top[i] + flux_coeff * dh;
                    if val > 0.0 { val } else { 0.0 }
                } else {
                    0.0
                };

                let mut fb = if y + 1 < GRID_H {
                    let ni = i + GRID_W;
                    let dh = h_here - (self.terrain[ni] + self.depth[ni]);
                    let val = FLUX_DAMP * self.f_bottom[i] + flux_coeff * dh;
                    if val > 0.0 { val } else { 0.0 }
                } else {
                    0.0
                };

                let out_vol = (fl + fr + ft + fb) * DT;
                let avail_vol = d_here * CELL_AREA;
                if out_vol > avail_vol && out_vol > 1.0e-15 {
                    let k = avail_vol / out_vol;
                    fl *= k;
                    fr *= k;
                    ft *= k;
                    fb *= k;
                }

                self.f_left[i] = fl;
                self.f_right[i] = fr;
                self.f_top[i] = ft;
                self.f_bottom[i] = fb;
            }
        }

        // 2. Integrate net flux into water depth and compute velocity field
        for y in 0..GRID_H {
            for x in 0..GRID_W {
                let i = y * GRID_W + x;
                let in_left = if x > 0 { self.f_right[i - 1] } else { 0.0 };
                let in_right = if x + 1 < GRID_W { self.f_left[i + 1] } else { 0.0 };
                let in_top = if y > 0 { self.f_bottom[i - GRID_W] } else { 0.0 };
                let in_bottom = if y + 1 < GRID_H { self.f_top[i + GRID_W] } else { 0.0 };

                let sum_in = in_left + in_right + in_top + in_bottom;
                let sum_out = self.f_left[i] + self.f_right[i] + self.f_top[i] + self.f_bottom[i];

                let d_old = self.depth[i];
                let mut d_new = d_old + DT * (sum_in - sum_out) / CELL_AREA;
                if d_new < 0.0 {
                    d_new = 0.0;
                }
                self.depth_next[i] = d_new;

                let d_bar = 0.5 * (d_old + d_new);
                if d_bar > 1.0e-5 {
                    let qx = 0.5 * (in_left - self.f_left[i] + self.f_right[i] - in_right);
                    let qy = 0.5 * (in_top - self.f_top[i] + self.f_bottom[i] - in_bottom);
                    self.u[i] = qx / (PIPE_LEN * d_bar);
                    self.v[i] = qy / (PIPE_LEN * d_bar);
                } else {
                    self.u[i] = 0.0;
                    self.v[i] = 0.0;
                }
            }
        }

        self.depth.copy_from_slice(&self.depth_next);
    }

    pub fn total_volume(&self) -> f64 {
        let mut vol = 0.0;
        for i in 0..CELLS {
            vol += self.depth[i] * CELL_AREA;
        }
        vol
    }
}
