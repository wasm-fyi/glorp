use crate::brdf::{eval_pbr_brdf_cos, eval_target_pdf, eval_target_pdf_4, luminance};
use crate::bvh::Bvh;
use crate::gbuffer::GBufferPixel;
use crate::scene::Scene;
use glam::{Vec2, Vec3};
use rand_chacha::rand_core::RngCore;
use rand_chacha::ChaCha8Rng;

#[inline]
pub fn next_f32(rng: &mut ChaCha8Rng) -> f32 {
    let bits = rng.next_u32() >> 8;
    (bits as f32) * (1.0 / 16777216.0)
}

#[derive(Clone, Copy, Debug, Default)]
pub struct LightSample {
    pub light_idx: u32,
    pub pos: Vec3,
    pub normal: Vec3,
    pub emission: Vec3,
}

/// Bitterli et al. (SIGGRAPH 2020) ReSTIR DI per-pixel M-weighted Reservoir.
#[derive(Clone, Copy, Debug, Default)]
pub struct Reservoir {
    pub sample: LightSample,
    pub w_sum: f32,
    pub m: u32,
    pub w_ucw: f32, // Unbiased Contribution Weight W = (1 / p_hat(y)) * (w_sum / M)
    pub target_pdf: f32,
    pub valid: bool,
}

impl Reservoir {
    #[inline]
    pub fn update(&mut self, candidate: LightSample, weight: f32, target_pdf: f32, rng: &mut ChaCha8Rng) {
        self.m = self.m.saturating_add(1);
        if weight <= 0.0 || !weight.is_finite() {
            return;
        }
        self.w_sum += weight;
        if !self.valid || (next_f32(rng) * self.w_sum < weight) {
            self.sample = candidate;
            self.target_pdf = target_pdf;
            self.valid = true;
        }
    }

    /// Merge another reservoir with an explicit MIS weight `mis_w`.
    #[inline]
    pub fn combine_weighted(
        &mut self,
        other: &Reservoir,
        target_pdf_at_curr: f32,
        mis_w: f32,
        rng: &mut ChaCha8Rng,
    ) {
        self.m = self.m.saturating_add(other.m);
        if !other.valid || target_pdf_at_curr <= 0.0 || other.w_ucw <= 0.0 || mis_w <= 0.0 {
            return;
        }
        let w = mis_w * target_pdf_at_curr * other.w_ucw * (other.m as f32);
        if w > 0.0 && w.is_finite() {
            self.w_sum += w;
            if !self.valid || (next_f32(rng) * self.w_sum < w) {
                self.sample = other.sample;
                self.target_pdf = target_pdf_at_curr;
                self.valid = true;
            }
        }
    }

    #[inline]
    pub fn finalize(&mut self) {
        if self.valid && self.m > 0 && self.target_pdf > 1e-7 {
            self.w_ucw = (self.w_sum / (self.m as f32)) / self.target_pdf;
            if !self.w_ucw.is_finite() {
                self.w_ucw = 0.0;
                self.valid = false;
            }
        } else {
            self.w_ucw = 0.0;
        }
    }
}

/// Pass 1: Initial RIS Candidate Generation (M=16 candidates in 4-wide relaxed-SIMD batches)
/// + Initial Visibility Shadow Ray test (Bitterli Algorithm 4).
pub fn initial_ris_pass(
    scene: &Scene,
    bvh: &Bvh,
    gbuf: &[GBufferPixel],
    rng: &mut ChaCha8Rng,
) -> (Vec<Reservoir>, u64) {
    let mut reservoirs = vec![Reservoir::default(); gbuf.len()];
    let mut shadow_rays = 0u64;

    for (idx, g) in gbuf.iter().enumerate() {
        if !g.valid {
            continue;
        }
        let mut r = Reservoir::default();

        // 16 candidates evaluated in 4 batches of 4 via Wasm 3.0 relaxed-SIMD
        for _batch in 0..4 {
            let mut lpos_x = [0.0f32; 4];
            let mut lpos_y = [0.0f32; 4];
            let mut lpos_z = [0.0f32; 4];
            let mut ln_x = [0.0f32; 4];
            let mut ln_y = [0.0f32; 4];
            let mut ln_z = [0.0f32; 4];
            let mut le_lum = [0.0f32; 4];
            let mut cands = [LightSample::default(); 4];
            let mut inv_src_pdf = [0.0f32; 4];

            for lane in 0..4 {
                let (li, p_light) = scene.alias_table.sample(next_f32(rng), next_f32(rng));
                let light = &scene.lights[li];
                let uv = Vec2::new(next_f32(rng), next_f32(rng));
                let (pos, normal, p_area) = light.sample_point(uv);
                let src_pdf = (p_light * p_area).max(1e-7);

                lpos_x[lane] = pos.x;
                lpos_y[lane] = pos.y;
                lpos_z[lane] = pos.z;
                ln_x[lane] = normal.x;
                ln_y[lane] = normal.y;
                ln_z[lane] = normal.z;
                le_lum[lane] = luminance(light.emission);
                inv_src_pdf[lane] = 1.0 / src_pdf;
                cands[lane] = LightSample {
                    light_idx: li as u32,
                    pos,
                    normal,
                    emission: light.emission,
                };
            }

            let phat4 = eval_target_pdf_4(
                g.pos,
                g.normal,
                g.view_dir,
                g.albedo,
                g.metallic,
                g.roughness,
                lpos_x,
                lpos_y,
                lpos_z,
                ln_x,
                ln_y,
                ln_z,
                le_lum,
            );

            for lane in 0..4 {
                let p_hat = phat4[lane];
                let w = p_hat * inv_src_pdf[lane];
                r.update(cands[lane], w, p_hat, rng);
            }
        }

        // Re-evaluate exact full RGB GGX target PDF for selected sample and test shadow visibility
        if r.valid {
            let exact_p = eval_target_pdf(
                g.pos,
                g.normal,
                g.view_dir,
                g.albedo,
                g.metallic,
                g.roughness,
                r.sample.pos,
                r.sample.normal,
                r.sample.emission,
            );
            r.target_pdf = exact_p;
            r.finalize();
            shadow_rays += 1;
            if r.w_ucw > 0.0 && !bvh.visible(g.pos, r.sample.pos, g.geom_normal) {
                r.w_ucw = 0.0;
                r.w_sum = 0.0;
            }
        }
        reservoirs[idx] = r;
    }

    (reservoirs, shadow_rays)
}

/// Pass 2: Temporal Reprojection Reuse with motion vectors, M-clamping (20x), and pairwise MIS.
pub fn temporal_reuse_pass(
    curr_res: &[Reservoir],
    prev_res: &[Reservoir],
    curr_gbuf: &[GBufferPixel],
    prev_gbuf: &[GBufferPixel],
    width: usize,
    height: usize,
    rng: &mut ChaCha8Rng,
) -> Vec<Reservoir> {
    let mut out = curr_res.to_vec();

    for y in 0..height {
        for x in 0..width {
            let idx = y * width + x;
            let g = &curr_gbuf[idx];
            if !g.valid {
                continue;
            }

            let prev_x = (x as f32 + g.motion.x).round() as isize;
            let prev_y = (y as f32 + g.motion.y).round() as isize;
            if prev_x < 0 || prev_x >= width as isize || prev_y < 0 || prev_y >= height as isize {
                continue;
            }
            let pidx = (prev_y as usize) * width + (prev_x as usize);
            let pg = &prev_gbuf[pidx];
            if !g.is_similar(pg) {
                continue;
            }

            let c_r = &curr_res[idx];
            let mut p_r = prev_res[pidx];
            // Bitterli temporal M-clamping (cap historical contribution at 20x current M)
            let max_m = (c_r.m.max(1) * 20).min(320);
            if p_r.m > max_m {
                p_r.m = max_m;
            }

            // Pairwise balance-heuristic MIS between current and temporal reservoir
            let p_curr_at_curr = c_r.target_pdf;
            let p_curr_at_prev = if c_r.valid {
                eval_target_pdf(
                    pg.pos,
                    pg.normal,
                    pg.view_dir,
                    pg.albedo,
                    pg.metallic,
                    pg.roughness,
                    c_r.sample.pos,
                    c_r.sample.normal,
                    c_r.sample.emission,
                )
            } else {
                0.0
            };
            let p_prev_at_curr = if p_r.valid {
                eval_target_pdf(
                    g.pos,
                    g.normal,
                    g.view_dir,
                    g.albedo,
                    g.metallic,
                    g.roughness,
                    p_r.sample.pos,
                    p_r.sample.normal,
                    p_r.sample.emission,
                )
            } else {
                0.0
            };
            let p_prev_at_prev = p_r.target_pdf;

            let mc = c_r.m as f32;
            let mp = p_r.m as f32;

            let mis_c = {
                let num = mc * p_curr_at_curr;
                let den = num + mp * p_curr_at_prev;
                if den > 1e-8 { num / den } else { 1.0 }
            };
            let mis_p = {
                let num = mp * p_prev_at_prev;
                let den = mc * p_prev_at_curr + num;
                if den > 1e-8 { num / den } else { 0.0 }
            };

            let mut merged = Reservoir::default();
            merged.combine_weighted(c_r, p_curr_at_curr, mis_c, rng);
            merged.combine_weighted(&p_r, p_prev_at_curr, mis_p, rng);
            merged.m = c_r.m.saturating_add(p_r.m).min(384);
            if merged.valid && merged.target_pdf > 1e-7 {
                merged.w_ucw = merged.w_sum / merged.target_pdf;
                if !merged.w_ucw.is_finite() {
                    merged.w_ucw = 0.0;
                }
            } else {
                merged.w_ucw = 0.0;
            }
            out[idx] = merged;
        }
    }
    out
}

/// Pass 3: Unbiased Spatial Reuse with disk neighborhood sampling, pairwise MIS, and visibility validation.
pub fn spatial_reuse_pass(
    src_res: &[Reservoir],
    gbuf: &[GBufferPixel],
    bvh: &Bvh,
    width: usize,
    height: usize,
    radius: f32,
    num_neighbors: usize,
    rng: &mut ChaCha8Rng,
) -> (Vec<Reservoir>, u64) {
    let mut out = vec![Reservoir::default(); src_res.len()];
    let mut vis_rays = 0u64;

    for y in 0..height {
        for x in 0..width {
            let idx = y * width + x;
            let g = &gbuf[idx];
            if !g.valid {
                continue;
            }
            let center = &src_res[idx];
            let mut merged = Reservoir::default();
            let mut m_total = center.m;
            let mut valid_neighbors = 0usize;

            let mc = (center.m as f32).max(1.0);
            let mut neighbor_indices = [0usize; 8];
            for _ in 0..num_neighbors {
                let ang = next_f32(rng) * core::f32::consts::TAU;
                let r = libm::sqrtf(next_f32(rng)) * radius;
                let nx = (x as f32 + r * libm::cosf(ang)).round() as isize;
                let ny = (y as f32 + r * libm::sinf(ang)).round() as isize;
                if nx < 0 || nx >= width as isize || ny < 0 || ny >= height as isize {
                    continue;
                }
                let nidx = (ny as usize) * width + (nx as usize);
                if nidx == idx {
                    continue;
                }
                if g.is_similar(&gbuf[nidx]) && valid_neighbors < 8 {
                    neighbor_indices[valid_neighbors] = nidx;
                    valid_neighbors += 1;
                }
            }

            let inv_k = 1.0 / ((valid_neighbors + 1) as f32);
            let mut canonical_mis = inv_k;

            for k in 0..valid_neighbors {
                let nidx = neighbor_indices[k];
                let ng = &gbuf[nidx];
                let nr = &src_res[nidx];
                let mn = (nr.m as f32).max(1.0);

                // Pairwise MIS contribution of center sample evaluated at neighbor
                if center.valid {
                    let p_c_at_n = eval_target_pdf(
                        ng.pos,
                        ng.normal,
                        ng.view_dir,
                        ng.albedo,
                        ng.metallic,
                        ng.roughness,
                        center.sample.pos,
                        center.sample.normal,
                        center.sample.emission,
                    );
                    let den = mc * center.target_pdf + mn * p_c_at_n;
                    if den > 1e-8 {
                        canonical_mis += inv_k * (mc * center.target_pdf / den);
                    }
                }

                // Evaluate neighbor sample at center + shadow visibility check for unbiasedness
                let mut p_n_at_c = if nr.valid {
                    eval_target_pdf(
                        g.pos,
                        g.normal,
                        g.view_dir,
                        g.albedo,
                        g.metallic,
                        g.roughness,
                        nr.sample.pos,
                        nr.sample.normal,
                        nr.sample.emission,
                    )
                } else {
                    0.0
                };

                if p_n_at_c > 0.0 {
                    vis_rays += 1;
                    if !bvh.visible(g.pos, nr.sample.pos, g.geom_normal) {
                        p_n_at_c = 0.0;
                    }
                }

                let mis_n = if p_n_at_c > 0.0 {
                    let den = mc * p_n_at_c + mn * nr.target_pdf;
                    if den > 1e-8 {
                        inv_k * (mn * nr.target_pdf / den)
                    } else {
                        0.0
                    }
                } else {
                    0.0
                };

                if mis_n > 0.0 {
                    let w = mis_n * p_n_at_c * nr.w_ucw;
                    if w > 0.0 && w.is_finite() {
                        merged.w_sum += w;
                        if !merged.valid || (next_f32(rng) * merged.w_sum < w) {
                            merged.sample = nr.sample;
                            merged.target_pdf = p_n_at_c;
                            merged.valid = true;
                        }
                    }
                }
                m_total = m_total.saturating_add(nr.m);
            }

            // Merge canonical center sample with accumulated pairwise MIS weight
            if center.valid && center.w_ucw > 0.0 && center.target_pdf > 0.0 {
                let w = canonical_mis * center.target_pdf * center.w_ucw;
                if w > 0.0 && w.is_finite() {
                    merged.w_sum += w;
                    if !merged.valid || (next_f32(rng) * merged.w_sum < w) {
                        merged.sample = center.sample;
                        merged.target_pdf = center.target_pdf;
                        merged.valid = true;
                    }
                }
            }

            merged.m = m_total.min(512);
            if merged.valid && merged.target_pdf > 1e-7 {
                merged.w_ucw = merged.w_sum / merged.target_pdf;
                if !merged.w_ucw.is_finite() {
                    merged.w_ucw = 0.0;
                }
            } else {
                merged.w_ucw = 0.0;
            }
            out[idx] = merged;
        }
    }

    (out, vis_rays)
}

/// Pass 4: Final Direct Illumination shading from spatiotemporal reservoirs.
pub fn shade_reservoirs(reservoirs: &[Reservoir], gbuf: &[GBufferPixel]) -> Vec<Vec3> {
    let mut hdr = vec![Vec3::ZERO; gbuf.len()];
    for (idx, (r, g)) in reservoirs.iter().zip(gbuf.iter()).enumerate() {
        if !g.valid || !r.valid || r.w_ucw <= 0.0 {
            continue;
        }
        let to_l = r.sample.pos - g.pos;
        let dist_sq = to_l.length_squared();
        if dist_sq < 1e-5 {
            continue;
        }
        let l = to_l / libm::sqrtf(dist_sq);
        let cos_l = (-l).dot(r.sample.normal).max(0.0);
        if cos_l <= 1e-4 {
            continue;
        }
        let brdf_cos = eval_pbr_brdf_cos(g.normal, g.view_dir, l, g.albedo, g.metallic, g.roughness);
        let geom = cos_l / (dist_sq + 0.02);
        let rad = brdf_cos * r.sample.emission * (geom * r.w_ucw);
        if rad.is_finite() {
            hdr[idx] = rad.clamp(Vec3::ZERO, Vec3::splat(64.0));
        }
    }
    hdr
}
