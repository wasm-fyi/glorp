use crate::gerstner::{seabed_height, WaterVertex, WATER_N, WATER_VERTS};
use libm::{expf, fabsf, floorf, powf, sinf};
use nalgebra::{Matrix4, Perspective3, Point3, Vector3, Vector4};

pub const FB_W: usize = 96;
pub const FB_H: usize = 96;
pub const FB_PIXELS: usize = FB_W * FB_H;

pub const ISLAND_N: usize = 24;
pub const ISLAND_VERTS: usize = (ISLAND_N + 1) * (ISLAND_N + 1);

#[derive(Clone, Copy)]
pub struct TerrainVert {
    pub pos: Vector3<f32>,
    pub norm: Vector3<f32>,
    pub is_pillar: bool,
}

impl TerrainVert {
    pub const fn zero() -> Self {
        Self {
            pos: Vector3::new(0.0, 0.0, 0.0),
            norm: Vector3::new(0.0, 0.0, 0.0),
            is_pillar: false,
        }
    }
}

pub fn build_island_mesh(verts: &mut [TerrainVert; ISLAND_VERTS]) {
    let extent = 14.0f32;
    let eps = 0.15f32;
    for iz in 0..=ISLAND_N {
        let vz = (iz as f32) / (ISLAND_N as f32);
        let z = (vz - 0.5) * 2.0 * extent;
        for ix in 0..=ISLAND_N {
            let vx = (ix as f32) / (ISLAND_N as f32);
            let x = (vx - 0.5) * 2.0 * extent;

            let mut h = seabed_height(x, z);
            // Add a jagged basalt spire on the main island
            let sp = (x - 1.2) * (x - 1.2) + (z + 1.5) * (z + 1.5);
            let is_pillar = sp < 1.1;
            if is_pillar {
                h += 2.2 * (1.0 - sp / 1.1);
            }

            let hx0 = seabed_height(x - eps, z);
            let hx1 = seabed_height(x + eps, z);
            let hz0 = seabed_height(x, z - eps);
            let hz1 = seabed_height(x, z + eps);
            let n = Vector3::new((hx0 - hx1) / (2.0 * eps), 1.0, (hz0 - hz1) / (2.0 * eps)).normalize();

            verts[iz * (ISLAND_N + 1) + ix] = TerrainVert {
                pos: Vector3::new(x, h, z),
                norm: n,
                is_pillar,
            };
        }
    }
}

#[inline]
fn clamp01(x: f32) -> f32 {
    if x < 0.0 {
        0.0
    } else if x > 1.0 {
        1.0
    } else {
        x
    }
}

#[inline]
fn lerp(a: f32, b: f32, t: f32) -> f32 {
    a + (b - a) * t
}

#[inline]
fn smoothstep(e0: f32, e1: f32, x: f32) -> f32 {
    let t = clamp01((x - e0) / (e1 - e0));
    t * t * (3.0 - 2.0 * t)
}

#[inline]
pub fn pack_rgba(r: f32, g: f32, b: f32) -> u32 {
    let ir = (clamp01(r) * 255.0 + 0.5) as u32;
    let ig = (clamp01(g) * 255.0 + 0.5) as u32;
    let ib = (clamp01(b) * 255.0 + 0.5) as u32;
    (0xFFu32 << 24) | (ib << 16) | (ig << 8) | ir
}

#[inline]
fn unpack_rgb(c: u32) -> Vector3<f32> {
    Vector3::new(
        ((c & 0xFF) as f32) / 255.0,
        (((c >> 8) & 0xFF) as f32) / 255.0,
        (((c >> 16) & 0xFF) as f32) / 255.0,
    )
}

/// Eric Lengyel's Oblique Near-Plane Clipping Projection Matrix.
/// Clips geometry below the plane `clip_plane_cam` at the near plane (`z_ndc = -1`).
pub fn modify_projection_oblique_near_plane(
    proj: &Matrix4<f32>,
    clip_plane_cam: Vector4<f32>,
) -> Matrix4<f32> {
    let sgn = |v: f32| -> f32 {
        if v > 0.0 {
            1.0
        } else if v < 0.0 {
            -1.0
        } else {
            0.0
        }
    };
    let inv = match proj.try_inverse() {
        Some(m) => m,
        None => return *proj,
    };
    let q = inv * Vector4::new(sgn(clip_plane_cam.x), sgn(clip_plane_cam.y), 1.0, 1.0);
    let denom = clip_plane_cam.dot(&q);
    if fabsf(denom) < 1e-6 {
        return *proj;
    }
    let c = clip_plane_cam * (2.0 / denom);
    let mut out = *proj;
    out[(2, 0)] = c.x - proj[(3, 0)];
    out[(2, 1)] = c.y - proj[(3, 1)];
    out[(2, 2)] = c.z - proj[(3, 2)];
    out[(2, 3)] = c.w - proj[(3, 3)];
    out
}

pub fn build_perspective(fovy: f32, aspect: f32, znear: f32, zfar: f32) -> Matrix4<f32> {
    Perspective3::new(aspect, fovy, znear, zfar).to_homogeneous()
}

pub fn build_look_at(eye: Vector3<f32>, target: Vector3<f32>, up: Vector3<f32>) -> Matrix4<f32> {
    Matrix4::look_at_rh(&Point3::from(eye), &Point3::from(target), &up)
}

#[inline]
fn edge_fn(ax: f32, ay: f32, bx: f32, by: f32, cx: f32, cy: f32) -> f32 {
    (bx - ax) * (cy - ay) - (by - ay) * (cx - ax)
}

pub fn clear_sky(rgba: &mut [u32; FB_PIXELS], zbuf: &mut [f32; FB_PIXELS], flipped_y: bool) {
    for y in 0..FB_H {
        let t_raw = (y as f32) / ((FB_H - 1) as f32);
        let t = if flipped_y { 1.0 - t_raw } else { t_raw };
        let col = pack_rgba(lerp(0.24, 0.72, t), lerp(0.46, 0.80, t), lerp(0.78, 0.90, t));
        let row = y * FB_W;
        for x in 0..FB_W {
            rgba[row + x] = col;
            zbuf[row + x] = 1e9;
        }
    }
}

pub fn render_island(
    verts: &[TerrainVert; ISLAND_VERTS],
    vp: &Matrix4<f32>,
    sun_dir: Vector3<f32>,
    cull_cw: bool,
    rgba: &mut [u32; FB_PIXELS],
    zbuf: &mut [f32; FB_PIXELS],
) {
    let half_w = 0.5 * (FB_W as f32);
    let half_h = 0.5 * (FB_H as f32);
    let sun_n = sun_dir.normalize();

    for iz in 0..ISLAND_N {
        for ix in 0..ISLAND_N {
            let i0 = iz * (ISLAND_N + 1) + ix;
            let i1 = i0 + 1;
            let i2 = i0 + (ISLAND_N + 1);
            let i3 = i2 + 1;

            let tris = [[i0, i2, i1], [i1, i2, i3]];
            for tri in tris.iter() {
                let v0 = verts[tri[0]];
                let v1 = verts[tri[1]];
                let v2 = verts[tri[2]];

                let c0 = vp * Vector4::new(v0.pos.x, v0.pos.y, v0.pos.z, 1.0);
                let c1 = vp * Vector4::new(v1.pos.x, v1.pos.y, v1.pos.z, 1.0);
                let c2 = vp * Vector4::new(v2.pos.x, v2.pos.y, v2.pos.z, 1.0);
                if c0.w <= 0.1 || c1.w <= 0.1 || c2.w <= 0.1 {
                    continue;
                }

                let iw0 = 1.0 / c0.w;
                let iw1 = 1.0 / c1.w;
                let iw2 = 1.0 / c2.w;

                let sx0 = (c0.x * iw0 + 1.0) * half_w;
                let sy0 = (1.0 - c0.y * iw0) * half_h;
                let sz0 = c0.z * iw0;

                let sx1 = (c1.x * iw1 + 1.0) * half_w;
                let sy1 = (1.0 - c1.y * iw1) * half_h;
                let sz1 = c1.z * iw1;

                let sx2 = (c2.x * iw2 + 1.0) * half_w;
                let sy2 = (1.0 - c2.y * iw2) * half_h;
                let sz2 = c2.z * iw2;

                let area = edge_fn(sx0, sy0, sx1, sy1, sx2, sy2);
                if fabsf(area) < 1e-4 {
                    continue;
                }
                if cull_cw && area > 0.0 {
                    continue;
                }
                if !cull_cw && area < 0.0 {
                    continue;
                }
                let inv_area = 1.0 / area;
                let flip = if area < 0.0 { -1.0 } else { 1.0 };

                let fmin_x = sx0.min(sx1).min(sx2);
                let fmax_x = sx0.max(sx1).max(sx2);
                let fmin_y = sy0.min(sy1).min(sy2);
                let fmax_y = sy0.max(sy1).max(sy2);
                if fmax_x < 0.0 || fmin_x >= (FB_W as f32) || fmax_y < 0.0 || fmin_y >= (FB_H as f32) {
                    continue;
                }
                let min_x = floorf(fmin_x.max(0.0)) as usize;
                let max_x = (floorf(fmax_x.min((FB_W - 1) as f32)) as usize + 1).min(FB_W - 1);
                let min_y = floorf(fmin_y.max(0.0)) as usize;
                let max_y = (floorf(fmax_y.min((FB_H - 1) as f32)) as usize + 1).min(FB_H - 1);
                if min_x > max_x || min_y > max_y {
                    continue;
                }

                for py in min_y..=max_y {
                    let fy = (py as f32) + 0.5;
                    for px in min_x..=max_x {
                        let fx = (px as f32) + 0.5;
                        let w0 = edge_fn(sx1, sy1, sx2, sy2, fx, fy) * flip;
                        let w1 = edge_fn(sx2, sy2, sx0, sy0, fx, fy) * flip;
                        let w2 = edge_fn(sx0, sy0, sx1, sy1, fx, fy) * flip;
                        if w0 < 0.0 || w1 < 0.0 || w2 < 0.0 {
                            continue;
                        }
                        let b0 = (w0 * flip) * inv_area;
                        let b1 = (w1 * flip) * inv_area;
                        let b2 = (w2 * flip) * inv_area;

                        let depth = b0 * sz0 + b1 * sz1 + b2 * sz2;
                        // Oblique near-plane clipping cleanly clips z < -1.0!
                        if depth < -1.0 || depth > 1.0 {
                            continue;
                        }
                        let pidx = py * FB_W + px;
                        if depth >= zbuf[pidx] {
                            continue;
                        }
                        zbuf[pidx] = depth;

                        let w = 1.0 / (b0 * iw0 + b1 * iw1 + b2 * iw2);
                        let wy = (b0 * v0.pos.y * iw0 + b1 * v1.pos.y * iw1 + b2 * v2.pos.y * iw2) * w;
                        let n = ((v0.norm * (b0 * iw0) + v1.norm * (b1 * iw1) + v2.norm * (b2 * iw2)) * w).normalize();

                        let ndotl = n.dot(&sun_n).max(0.0);
                        let pillar_w = if v0.is_pillar { 0.45 } else { 0.0 };
                        let sand_w = smoothstep(0.35, -0.05, wy);
                        let grass_w = smoothstep(0.25, 0.85, wy) * smoothstep(0.65, 0.92, n.y);
                        // Rock base -> blend sand near shoreline -> blend moss/grass above
                        let mut r = lerp(0.38 - pillar_w * 0.14, 0.78, sand_w);
                        let mut g = lerp(0.36 - pillar_w * 0.14, 0.70, sand_w);
                        let mut b = lerp(0.34 - pillar_w * 0.12, 0.52, sand_w);
                        r = lerp(r, 0.24, grass_w);
                        g = lerp(g, 0.44, grass_w);
                        b = lerp(b, 0.18, grass_w);

                        let lit = 0.28 + 0.82 * ndotl;
                        rgba[pidx] = pack_rgba(r * lit, g * lit, b * lit);
                    }
                }
            }
        }
    }
}

pub fn render_gerstner_water(
    water_verts: &[WaterVertex; WATER_VERTS],
    vp: &Matrix4<f32>,
    cam_pos: Vector3<f32>,
    sun_dir: Vector3<f32>,
    refl_fb: &[u32; FB_PIXELS],
    rgba: &mut [u32; FB_PIXELS],
    zbuf: &mut [f32; FB_PIXELS],
) {
    let half_w = 0.5 * (FB_W as f32);
    let half_h = 0.5 * (FB_H as f32);
    let sun_n = sun_dir.normalize();

    for iz in 0..WATER_N {
        for ix in 0..WATER_N {
            let i0 = iz * (WATER_N + 1) + ix;
            let i1 = i0 + 1;
            let i2 = i0 + (WATER_N + 1);
            let i3 = i2 + 1;

            let tris = [[i0, i2, i1], [i1, i2, i3]];
            for tri in tris.iter() {
                let v0 = water_verts[tri[0]];
                let v1 = water_verts[tri[1]];
                let v2 = water_verts[tri[2]];

                let c0 = vp * Vector4::new(v0.pos.x, v0.pos.y, v0.pos.z, 1.0);
                let c1 = vp * Vector4::new(v1.pos.x, v1.pos.y, v1.pos.z, 1.0);
                let c2 = vp * Vector4::new(v2.pos.x, v2.pos.y, v2.pos.z, 1.0);
                if c0.w <= 0.1 || c1.w <= 0.1 || c2.w <= 0.1 {
                    continue;
                }

                let iw0 = 1.0 / c0.w;
                let iw1 = 1.0 / c1.w;
                let iw2 = 1.0 / c2.w;

                let sx0 = (c0.x * iw0 + 1.0) * half_w;
                let sy0 = (1.0 - c0.y * iw0) * half_h;
                let sz0 = c0.z * iw0;

                let sx1 = (c1.x * iw1 + 1.0) * half_w;
                let sy1 = (1.0 - c1.y * iw1) * half_h;
                let sz1 = c1.z * iw1;

                let sx2 = (c2.x * iw2 + 1.0) * half_w;
                let sy2 = (1.0 - c2.y * iw2) * half_h;
                let sz2 = c2.z * iw2;

                let area = edge_fn(sx0, sy0, sx1, sy1, sx2, sy2);
                if area > -1e-4 {
                    continue;
                }
                let inv_area = 1.0 / area;

                let fmin_x = sx0.min(sx1).min(sx2);
                let fmax_x = sx0.max(sx1).max(sx2);
                let fmin_y = sy0.min(sy1).min(sy2);
                let fmax_y = sy0.max(sy1).max(sy2);
                if fmax_x < 0.0 || fmin_x >= (FB_W as f32) || fmax_y < 0.0 || fmin_y >= (FB_H as f32) {
                    continue;
                }
                let min_x = floorf(fmin_x.max(0.0)) as usize;
                let max_x = (floorf(fmax_x.min((FB_W - 1) as f32)) as usize + 1).min(FB_W - 1);
                let min_y = floorf(fmin_y.max(0.0)) as usize;
                let max_y = (floorf(fmax_y.min((FB_H - 1) as f32)) as usize + 1).min(FB_H - 1);
                if min_x > max_x || min_y > max_y {
                    continue;
                }

                for py in min_y..=max_y {
                    let fy = (py as f32) + 0.5;
                    for px in min_x..=max_x {
                        let fx = (px as f32) + 0.5;
                        let w0 = edge_fn(sx1, sy1, sx2, sy2, fx, fy);
                        let w1 = edge_fn(sx2, sy2, sx0, sy0, fx, fy);
                        let w2 = edge_fn(sx0, sy0, sx1, sy1, fx, fy);
                        if w0 > 0.0 || w1 > 0.0 || w2 > 0.0 {
                            continue;
                        }
                        let b0 = w0 * inv_area;
                        let b1 = w1 * inv_area;
                        let b2 = w2 * inv_area;

                        let depth = b0 * sz0 + b1 * sz1 + b2 * sz2;
                        if depth < -1.0 || depth > 1.0 {
                            continue;
                        }
                        let pidx = py * FB_W + px;
                        if depth >= zbuf[pidx] {
                            continue;
                        }
                        zbuf[pidx] = depth;

                        let w = 1.0 / (b0 * iw0 + b1 * iw1 + b2 * iw2);
                        let world_p = (v0.pos * (b0 * iw0) + v1.pos * (b1 * iw1) + v2.pos * (b2 * iw2)) * w;
                        let n = ((v0.norm * (b0 * iw0) + v1.norm * (b1 * iw1) + v2.norm * (b2 * iw2)) * w).normalize();
                        let sb_y = (b0 * v0.seabed_y * iw0 + b1 * v1.seabed_y * iw1 + b2 * v2.seabed_y * iw2) * w;
                        let crest = (b0 * v0.crest * iw0 + b1 * v1.crest * iw1 + b2 * v2.crest * iw2) * w;

                        let water_depth = (world_p.y - sb_y).max(0.0);

                        // Sample planar reflection buffer with vertical flip & Gerstner normal distortion
                        let rx_f = ((px as f32) + n.x * 7.5).clamp(0.0, (FB_W - 1) as f32);
                        let ry_f = (((FB_H - 1 - py) as f32) + n.z * 7.5).clamp(0.0, (FB_H - 1) as f32);
                        let refl_col = unpack_rgb(refl_fb[(ry_f as usize) * FB_W + (rx_f as usize)]);

                        // Refracted underwater seabed + Beer-Lambert depth absorption
                        let refr_bg = unpack_rgb(rgba[pidx]);
                        let absorb_r = expf(-water_depth * 1.45);
                        let absorb_g = expf(-water_depth * 0.52);
                        let absorb_b = expf(-water_depth * 0.34);
                        let deep = Vector3::new(0.03, 0.16, 0.24);
                        let refr = Vector3::new(
                            lerp(deep.x, refr_bg.x, absorb_r),
                            lerp(deep.y, refr_bg.y, absorb_g),
                            lerp(deep.z, refr_bg.z, absorb_b),
                        );

                        // Schlick Fresnel
                        let view_dir = (cam_pos - world_p).normalize();
                        let ndotv = n.dot(&view_dir).clamp(0.0, 1.0);
                        let fresnel = 0.02 + 0.98 * powf(1.0 - ndotv, 5.0);

                        // Sun specular glint
                        let half_v = (sun_n + view_dir).normalize();
                        let spec = powf(n.dot(&half_v).max(0.0), 120.0) * 1.35;

                        // Shoreline foam + wave-crest whitecaps
                        let shore_foam = 1.0 - smoothstep(0.02, 0.42, water_depth);
                        let foam_pat = 0.5 + 0.5 * sinf(world_p.x * 5.2 + world_p.z * 4.7);
                        let crest_foam = smoothstep(0.45, 0.72, crest) * foam_pat * 0.65;
                        let foam = clamp01(shore_foam * (0.65 + 0.35 * foam_pat) + crest_foam);

                        let water_rgb = refl_col * fresnel + refr * (1.0 - fresnel) + Vector3::new(spec, spec * 0.96, spec * 0.85);
                        let final_r = lerp(water_rgb.x, 0.94, foam);
                        let final_g = lerp(water_rgb.y, 0.97, foam);
                        let final_b = lerp(water_rgb.z, 0.99, foam);

                        rgba[pidx] = pack_rgba(final_r, final_g, final_b);
                    }
                }
            }
        }
    }
}
