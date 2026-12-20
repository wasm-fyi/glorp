use crate::mesh::SceneMesh;
use glam::{Mat4, Vec3, Vec4};

pub const WIDTH: usize = 160;
pub const HEIGHT: usize = 120;
pub const NUM_PIX: usize = WIDTH * HEIGHT;

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum ShadeMode {
    Gouraud,
    BlinnPhong,
}

pub struct LightRig {
    pub pos_a: Vec3,
    pub col_a: Vec3,
    pub pos_b: Vec3,
    pub col_b: Vec3,
    pub ambient: Vec3,
}

pub struct RenderOutput {
    pub rgb: [u8; NUM_PIX * 3],
    pub zbuf: [f32; NUM_PIX],
    pub pixels_drawn: u32,
    pub peak_luminance: f32,
}

impl RenderOutput {
    pub const fn new() -> Self {
        Self {
            rgb: [0; NUM_PIX * 3],
            zbuf: [1.0; NUM_PIX],
            pixels_drawn: 0,
            peak_luminance: 0.0,
        }
    }

    pub fn clear(&mut self) {
        let mut i = 0usize;
        while i < NUM_PIX {
            self.rgb[i * 3 + 0] = 16;
            self.rgb[i * 3 + 1] = 20;
            self.rgb[i * 3 + 2] = 30;
            self.zbuf[i] = 1.0;
            i += 1;
        }
        self.pixels_drawn = 0;
        self.peak_luminance = 0.0;
    }
}

#[derive(Clone, Copy)]
struct ScanVert {
    sx: f32,
    sy: f32,
    z: f32,
    inv_w: f32,
    // Attribute payload divided by w (for perspective-correct Blinn-Phong) or vertex color (Gouraud)
    a0: Vec3, // world_pos * inv_w (Phong) or lit_rgb * inv_w (Gouraud)
    a1: Vec3, // world_normal * inv_w (Phong) or unused
    a2: Vec3, // albedo * inv_w (Phong)
    shininess_iw: f32,
}

impl ScanVert {
    fn lerp(a: &Self, b: &Self, t: f32) -> Self {
        Self {
            sx: a.sx + (b.sx - a.sx) * t,
            sy: a.sy + (b.sy - a.sy) * t,
            z: a.z + (b.z - a.z) * t,
            inv_w: a.inv_w + (b.inv_w - a.inv_w) * t,
            a0: a.a0 + (b.a0 - a.a0) * t,
            a1: a.a1 + (b.a1 - a.a1) * t,
            a2: a.a2 + (b.a2 - a.a2) * t,
            shininess_iw: a.shininess_iw + (b.shininess_iw - a.shininess_iw) * t,
        }
    }
}

#[inline(always)]
fn eval_blinn_phong(
    world_pos: Vec3,
    normal: Vec3,
    albedo: Vec3,
    shininess: f32,
    cam_pos: Vec3,
    lights: &LightRig,
) -> Vec3 {
    let n = normal.normalize();
    let v = (cam_pos - world_pos).normalize();
    let mut col = albedo * lights.ambient;

    // Light A (warm key light)
    let l_a = (lights.pos_a - world_pos).normalize();
    let ndotl_a = n.dot(l_a).max(0.0);
    if ndotl_a > 0.0 {
        let h_a = (l_a + v).normalize();
        let spec_a = libm::powf(n.dot(h_a).max(0.0), shininess);
        col += (albedo * ndotl_a + Vec3::splat(0.75 * spec_a)) * lights.col_a;
    }

    // Light B (cool rim/fill light)
    let l_b = (lights.pos_b - world_pos).normalize();
    let ndotl_b = n.dot(l_b).max(0.0);
    if ndotl_b > 0.0 {
        let h_b = (l_b + v).normalize();
        let spec_b = libm::powf(n.dot(h_b).max(0.0), shininess * 0.75);
        col += (albedo * ndotl_b + Vec3::splat(0.65 * spec_b)) * lights.col_b;
    }

    col
}

#[inline(always)]
fn clamp_u8(x: f32) -> u8 {
    let v = x * 255.0 + 0.5;
    if v <= 0.0 {
        0
    } else if v >= 255.0 {
        255
    } else {
        v as u8
    }
}

#[allow(clippy::too_many_arguments)]
fn rasterize_flat_span(
    y: i32,
    left: &ScanVert,
    right: &ScanVert,
    mode: ShadeMode,
    cam_pos: Vec3,
    lights: &LightRig,
    out: &mut RenderOutput,
) {
    if y < 0 || y >= HEIGHT as i32 {
        return;
    }
    let (l, r) = if left.sx <= right.sx { (left, right) } else { (right, left) };
    let dx = r.sx - l.sx;
    if dx < 1e-4 {
        return;
    }
    let inv_dx = 1.0 / dx;

    let mut x_start = libm::ceilf(l.sx - 0.5) as i32;
    let mut x_end = libm::floorf(r.sx - 0.5) as i32;
    if x_start < 0 {
        x_start = 0;
    }
    if x_end >= WIDTH as i32 {
        x_end = (WIDTH as i32) - 1;
    }
    if x_start > x_end {
        return;
    }

    // Incremental scanline step slopes
    let dz = (r.z - l.z) * inv_dx;
    let diw = (r.inv_w - l.inv_w) * inv_dx;
    let da0 = (r.a0 - l.a0) * inv_dx;
    let da1 = (r.a1 - l.a1) * inv_dx;
    let da2 = (r.a2 - l.a2) * inv_dx;
    let dsh = (r.shininess_iw - l.shininess_iw) * inv_dx;

    let prestep = ((x_start as f32) + 0.5) - l.sx;
    let mut z = l.z + dz * prestep;
    let mut iw = l.inv_w + diw * prestep;
    let mut a0 = l.a0 + da0 * prestep;
    let mut a1 = l.a1 + da1 * prestep;
    let mut a2 = l.a2 + da2 * prestep;
    let mut sh = l.shininess_iw + dsh * prestep;

    let row_off = (y as usize) * WIDTH;
    let mut x = x_start;
    while x <= x_end {
        let idx = row_off + (x as usize);
        if z < out.zbuf[idx] && z > 0.0 && iw > 1e-7 {
            out.zbuf[idx] = z;
            let w = 1.0 / iw;
            let color = match mode {
                ShadeMode::Gouraud => a0 * w,
                ShadeMode::BlinnPhong => {
                    let wp = a0 * w;
                    let wn = a1 * w;
                    let alb = a2 * w;
                    let shin = sh * w;
                    eval_blinn_phong(wp, wn, alb, shin, cam_pos, lights)
                }
            };

            let lum = 0.299 * color.x + 0.587 * color.y + 0.114 * color.z;
            if lum > out.peak_luminance {
                out.peak_luminance = lum;
            }

            // Soft filmic tone-map
            let tr = color.x / (1.0 + color.x * 0.35);
            let tg = color.y / (1.0 + color.y * 0.35);
            let tb = color.z / (1.0 + color.z * 0.35);
            out.rgb[idx * 3 + 0] = clamp_u8(tr);
            out.rgb[idx * 3 + 1] = clamp_u8(tg);
            out.rgb[idx * 3 + 2] = clamp_u8(tb);
            out.pixels_drawn += 1;
        }
        z += dz;
        iw += diw;
        a0 += da0;
        a1 += da1;
        a2 += da2;
        sh += dsh;
        x += 1;
    }
}

fn scanline_triangle(
    mut v0: ScanVert,
    mut v1: ScanVert,
    mut v2: ScanVert,
    mode: ShadeMode,
    cam_pos: Vec3,
    lights: &LightRig,
    out: &mut RenderOutput,
) {
    // Sort vertices top-to-bottom: v0.sy <= v1.sy <= v2.sy
    if v0.sy > v1.sy {
        core::mem::swap(&mut v0, &mut v1);
    }
    if v1.sy > v2.sy {
        core::mem::swap(&mut v1, &mut v2);
    }
    if v0.sy > v1.sy {
        core::mem::swap(&mut v0, &mut v1);
    }

    let total_h = v2.sy - v0.sy;
    if total_h < 0.05 {
        return;
    }

    let y_top = (libm::ceilf(v0.sy - 0.5) as i32).max(0);
    let y_bot = (libm::floorf(v2.sy - 0.5) as i32).min((HEIGHT as i32) - 1);

    let mut y = y_top;
    while y <= y_bot {
        let py = (y as f32) + 0.5;
        let t_long = ((py - v0.sy) / total_h).max(0.0).min(1.0);
        let edge_long = ScanVert::lerp(&v0, &v2, t_long);

        let edge_short = if py < v1.sy {
            let h_upper = (v1.sy - v0.sy).max(1e-5);
            let t = ((py - v0.sy) / h_upper).max(0.0).min(1.0);
            ScanVert::lerp(&v0, &v1, t)
        } else {
            let h_lower = (v2.sy - v1.sy).max(1e-5);
            let t = ((py - v1.sy) / h_lower).max(0.0).min(1.0);
            ScanVert::lerp(&v1, &v2, t)
        };

        rasterize_flat_span(y, &edge_long, &edge_short, mode, cam_pos, lights, out);
        y += 1;
    }
}

pub fn render_scene(
    mesh: &SceneMesh,
    view: Mat4,
    proj: Mat4,
    cam_pos: Vec3,
    lights: &LightRig,
    mode: ShadeMode,
    out: &mut RenderOutput,
) {
    out.clear();
    let vp = proj * view;

    let mut ti = 0usize;
    while ti < mesh.num_tris {
        let tri = mesh.tris[ti];
        let v_arr = [
            mesh.verts[tri.i0 as usize],
            mesh.verts[tri.i1 as usize],
            mesh.verts[tri.i2 as usize],
        ];

        let mut sv = [ScanVert {
            sx: 0.0,
            sy: 0.0,
            z: 0.0,
            inv_w: 0.0,
            a0: Vec3::ZERO,
            a1: Vec3::ZERO,
            a2: Vec3::ZERO,
            shininess_iw: 0.0,
        }; 3];
        let mut behind = false;
        let mut k = 0usize;
        while k < 3 {
            let v = &v_arr[k];
            let cp = vp * Vec4::new(v.pos.x, v.pos.y, v.pos.z, 1.0);
            if cp.w <= 0.15 {
                behind = true;
                break;
            }
            let iw = 1.0 / cp.w;
            let sx = (cp.x * iw * 0.5 + 0.5) * (WIDTH as f32);
            let sy = (0.5 - cp.y * iw * 0.5) * (HEIGHT as f32);
            let z = cp.z * iw * 0.5 + 0.5;

            sv[k] = match mode {
                ShadeMode::Gouraud => {
                    let lit = eval_blinn_phong(v.pos, v.normal, v.albedo, v.shininess, cam_pos, lights);
                    ScanVert {
                        sx,
                        sy,
                        z,
                        inv_w: iw,
                        a0: lit * iw,
                        a1: Vec3::ZERO,
                        a2: Vec3::ZERO,
                        shininess_iw: 0.0,
                    }
                }
                ShadeMode::BlinnPhong => ScanVert {
                    sx,
                    sy,
                    z,
                    inv_w: iw,
                    a0: v.pos * iw,
                    a1: v.normal * iw,
                    a2: v.albedo * iw,
                    shininess_iw: v.shininess * iw,
                },
            };
            k += 1;
        }

        if !behind {
            // Backface cull in screen space (positive cross = front-facing)
            let area = (sv[1].sx - sv[0].sx) * (sv[2].sy - sv[0].sy)
                - (sv[1].sy - sv[0].sy) * (sv[2].sx - sv[0].sx);
            if area > 0.05 {
                scanline_triangle(sv[0], sv[1], sv[2], mode, cam_pos, lights, out);
            }
        }

        ti += 1;
    }
}
