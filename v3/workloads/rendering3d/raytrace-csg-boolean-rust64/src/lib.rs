#![no_std]

extern crate alloc;

mod alloc_bump;
mod csg;

use alloc::vec;
use alloc::vec::Vec;
use core::panic::PanicInfo;
use libm::{floorf, powf, sqrtf};
use xxhash_rust::xxh3::xxh3_64;

use crate::alloc_bump::reset_heap;
use crate::csg::{
    build_csg_scene, eval_csg, merge_intersect, merge_subtract, merge_union, CsgNode, Primitive,
    Ray, Scene, Vec3,
};

extern "C" {
    fn glorp_abort() -> !;
}

#[inline(always)]
fn trap() -> ! { unsafe { glorp_abort() } }

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    trap()
}

const FB_W: usize = 84;
const FB_H: usize = 64;

struct Hit {
    t: f32,
    normal: Vec3,
    mat: u8,
}

fn first_positive_hit(scene: &Scene, ray: &Ray, max_t: f32) -> Option<Hit> {
    let ivs = eval_csg(&scene.nodes, scene.root, ray);
    let mut best: Option<Hit> = None;
    for i in 0..ivs.len {
        let iv = &ivs.items[i];
        if iv.t_enter > 1e-4 && iv.t_enter < max_t {
            best = Some(Hit {
                t: iv.t_enter,
                normal: iv.n_enter,
                mat: iv.mat_enter,
            });
            break;
        } else if iv.t_exit > 1e-4 && iv.t_exit < max_t {
            best = Some(Hit {
                t: iv.t_exit,
                normal: -iv.n_exit,
                mat: iv.mat_exit,
            });
            break;
        }
    }

    // Ground plane y = -1.15
    if ray.dir.y < -1e-5 {
        let tp = (-1.15 - ray.orig.y) / ray.dir.y;
        if tp > 1e-4 && tp < max_t {
            let replace = match best {
                None => true,
                Some(ref h) => tp < h.t,
            };
            if replace {
                best = Some(Hit {
                    t: tp,
                    normal: Vec3::new(0.0, 1.0, 0.0),
                    mat: 0,
                });
            }
        }
    }
    best
}

fn in_shadow(scene: &Scene, pos: Vec3, light_pos: Vec3) -> bool {
    let to_l = light_pos - pos;
    let dist = to_l.norm();
    let ray = Ray {
        orig: pos,
        dir: to_l / dist,
    };
    let ivs = eval_csg(&scene.nodes, scene.root, &ray);
    for i in 0..ivs.len {
        let iv = &ivs.items[i];
        if (iv.t_enter > 1e-3 && iv.t_enter < dist) || (iv.t_exit > 1e-3 && iv.t_exit < dist) {
            return true;
        }
    }
    false
}

fn mat_albedo(pos: Vec3, mat: u8) -> Vec3 {
    match mat {
        0 => {
            let cx = floorf(pos.x * 1.1) as i32;
            let cz = floorf(pos.z * 1.1) as i32;
            if ((cx + cz) & 1) == 0 {
                Vec3::new(0.74, 0.72, 0.68)
            } else {
                Vec3::new(0.28, 0.31, 0.36)
            }
        }
        1 => Vec3::new(0.86, 0.44, 0.22),
        2 => Vec3::new(0.92, 0.72, 0.28),
        3 => Vec3::new(0.26, 0.56, 0.76),
        4 => Vec3::new(0.84, 0.26, 0.42),
        5 => Vec3::new(0.95, 0.65, 0.72),
        _ => Vec3::new(0.45, 0.78, 0.52),
    }
}

fn verify_csg_kats() -> Option<u64> {
    // KAT 1: Sphere(r=1) \ offset Sphere(x=0.8, r=0.8) along +X ray from (-3,0,0)
    // Expects cavity cut: interval [-1.0, 0.0] with exit normal flipped from offset sphere entry (-1,0,0) -> (+1,0,0)
    let nodes = [
        CsgNode::Leaf(Primitive::Sphere {
            center: Vec3::new(0.0, 0.0, 0.0),
            radius: 1.0,
            mat: 1,
        }),
        CsgNode::Leaf(Primitive::Sphere {
            center: Vec3::new(0.8, 0.0, 0.0),
            radius: 0.8,
            mat: 2,
        }),
        CsgNode::Subtract(0, 1),
    ];
    let ray = Ray {
        orig: Vec3::new(-3.0, 0.0, 0.0),
        dir: Vec3::new(1.0, 0.0, 0.0),
    };
    let sub = eval_csg(&nodes, 2, &ray);
    if sub.len != 1 {
        return None;
    }
    let iv = &sub.items[0];
    if (iv.t_enter - 2.0).abs() > 1e-4 || (iv.t_exit - 3.0).abs() > 1e-4 {
        return None;
    }
    if (iv.n_exit.x - 1.0).abs() > 1e-4 {
        return None;
    }

    // KAT 2: Union of overlapping vs disjoint spheres, and empty intersection
    let a = eval_csg(&nodes, 0, &ray);
    let b = eval_csg(&nodes, 1, &ray);
    let uni = merge_union(&a, &b);
    let inter = merge_intersect(&a, &b);
    let self_sub = merge_subtract(&a, &a);
    if uni.len != 1 || inter.len != 1 || self_sub.len != 0 {
        return None;
    }

    let q0 = (iv.t_exit * 1000.0) as u64;
    let q1 = (uni.items[0].t_exit * 1000.0) as u64;
    Some(q0 ^ (q1 << 16))
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    reset_heap();

    let kat_sig = match verify_csg_kats() {
        Some(v) => v,
        None => return 0xDEAD0003,
    };

    let scene = build_csg_scene();
    let mut fb: Vec<u8> = vec![0u8; FB_W * FB_H * 4];
    let mut digest_acc = kat_sig ^ 0x9e3779b97f4a7c15;

    let cam_positions = [
        Vec3::new(0.2, 1.45, -4.35),
        Vec3::new(-2.3, 1.75, -3.75),
    ];
    let cam_targets = [
        Vec3::new(0.0, -0.1, 0.25),
        Vec3::new(0.1, -0.15, 0.2),
    ];

    let lights = [
        (Vec3::new(3.8, 5.2, -3.4), Vec3::new(1.0, 0.94, 0.86)),
        (Vec3::new(-4.2, 3.6, -2.5), Vec3::new(0.45, 0.58, 0.82)),
    ];

    let w_f = FB_W as f32;
    let h_f = FB_H as f32;
    let aspect = w_f / h_f;

    for cam_idx in 0..2 {
        let cam_p = cam_positions[cam_idx];
        let fwd = (cam_targets[cam_idx] - cam_p).normalize();
        let right = fwd.cross(&Vec3::new(0.0, 1.0, 0.0)).normalize();
        let up = right.cross(&fwd);

        let mut hit_count: u64 = 0;

        for py in 0..FB_H {
            let ny = 1.0 - 2.0 * ((py as f32 + 0.5) / h_f);
            for px in 0..FB_W {
                let nx = (2.0 * ((px as f32 + 0.5) / w_f) - 1.0) * aspect;
                let dir = (fwd * 1.65 + right * nx + up * ny).normalize();
                let ray = Ray { orig: cam_p, dir };

                let sky_t = (0.5 * (dir.y + 1.0)).clamp(0.0, 1.0);
                let mut col = Vec3::new(0.12, 0.16, 0.26) * (1.0 - sky_t)
                    + Vec3::new(0.55, 0.72, 0.92) * sky_t;

                if let Some(hit) = first_positive_hit(&scene, &ray, 30.0) {
                    hit_count += 1;
                    let pos = ray.orig + ray.dir * hit.t;
                    let n = hit.normal.normalize();
                    let albedo = mat_albedo(pos, hit.mat);

                    let mut accum = albedo * 0.18;
                    for &(lpos, lcol) in &lights {
                        let to_l = lpos - pos;
                        let ldir = to_l.normalize();
                        let ndotl = n.dot(&ldir).max(0.0);
                        if ndotl > 0.0 && !in_shadow(&scene, pos + n * 1e-3, lpos) {
                            let half_v = (ldir - dir).normalize();
                            let spec = powf(n.dot(&half_v).max(0.0), 32.0) * 0.35;
                            let diff = albedo.component_mul(&lcol) * ndotl;
                            accum += diff + lcol * spec;
                        }
                    }

                    let fog = (1.0 - libm::expf(-0.008 * hit.t * hit.t)).clamp(0.0, 0.9);
                    col = accum * (1.0 - fog) + col * fog;
                }

                let idx = (py * FB_W + px) * 4;
                fb[idx] = (sqrtf(col.x.clamp(0.0, 1.0)) * 255.0 + 0.5) as u8;
                fb[idx + 1] = (sqrtf(col.y.clamp(0.0, 1.0)) * 255.0 + 0.5) as u8;
                fb[idx + 2] = (sqrtf(col.z.clamp(0.0, 1.0)) * 255.0 + 0.5) as u8;
                fb[idx + 3] = 255;
            }
        }

        let frame_hash = xxh3_64(&fb);
        digest_acc = digest_acc.rotate_left(13) ^ frame_hash ^ hit_count;
    }

    digest_acc
}
