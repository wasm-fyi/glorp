use glam::{Quat, Vec3};
use rand_chacha::ChaCha8Rng;
use rand_chacha::rand_core::{RngCore, SeedableRng};
use smallvec::SmallVec;

pub type OrbDesc = [u64; 4];

#[derive(Clone, Copy)]
pub struct Landmark3D {
    pub pos: Vec3,
    pub desc: OrbDesc,
}

pub struct KeyframeObs {
    pub kf_id: usize,
    pub pose_pos: Vec3,
    pub desc_list: Vec<OrbDesc>,
    pub landmark_ids: Vec<u32>,
}

#[inline]
pub fn hamming256(a: &OrbDesc, b: &OrbDesc) -> u32 {
    (a[0] ^ b[0]).count_ones()
        + (a[1] ^ b[1]).count_ones()
        + (a[2] ^ b[2]).count_ones()
        + (a[3] ^ b[3]).count_ones()
}

fn perturb_orb(rng: &mut ChaCha8Rng, base: &OrbDesc, flips: u32) -> OrbDesc {
    let mut out = *base;
    for _ in 0..flips {
        let bit = (rng.next_u32() % 256) as usize;
        out[bit >> 6] ^= 1u64 << (bit & 63);
    }
    out
}

pub fn generate_slam_sequence(seed: u64) -> (Vec<Landmark3D>, Vec<KeyframeObs>) {
    let mut rng = ChaCha8Rng::seed_from_u64(seed);

    // 720 3D map landmarks distributed around a figure-8 corridor loop
    let mut landmarks = Vec::with_capacity(720);
    for i in 0..720 {
        let t = (i as f32 / 720.0) * core::f32::consts::TAU;
        let cx = 14.0 * libm::sinf(t);
        let cz = 8.5 * libm::sinf(2.0 * t);
        let side = if i % 2 == 0 { 1.0 } else { -1.0 };
        let nx = (rng.next_u32() as f32 / u32::MAX as f32) * 3.8 + 1.2;
        let ny = (rng.next_u32() as f32 / u32::MAX as f32) * 3.2 - 0.6;
        let pos = Vec3::new(cx + side * nx, ny, cz + side * nx * 0.6);
        let desc = [rng.next_u64(), rng.next_u64(), rng.next_u64(), rng.next_u64()];
        landmarks.push(Landmark3D { pos, desc });
    }

    // 84 keyframes completing 1.75 figure-8 loops (strong loop closures around kf 48..83 -> 0..35)
    let num_kfs = 84;
    let mut keyframes = Vec::with_capacity(num_kfs);

    for kf in 0..num_kfs {
        let phase = (kf as f32 / 48.0) * core::f32::consts::TAU;
        let pos = Vec3::new(14.0 * libm::sinf(phase), 0.25 * libm::sinf(phase * 3.0), 8.5 * libm::sinf(2.0 * phase));
        let vel = Vec3::new(
            14.0 * libm::cosf(phase),
            0.0,
            17.0 * libm::cosf(2.0 * phase),
        ).normalize_or_zero();
        let yaw = libm::atan2f(vel.x, vel.z);
        let rot = Quat::from_rotation_y(yaw);
        let inv_rot = rot.inverse();

        let mut scored: SmallVec<[(f32, usize); 256]> = SmallVec::new();
        for (lid, lm) in landmarks.iter().enumerate() {
            let local = inv_rot * (lm.pos - pos);
            if local.z > 0.8 && local.z < 11.5 && libm::fabsf(local.x) < local.z * 0.95 {
                scored.push((local.length_squared(), lid));
            }
        }
        scored.sort_by(|a, b| a.0.total_cmp(&b.0));

        let mut desc_list = Vec::new();
        let mut landmark_ids = Vec::new();
        for &(_d2, lid) in scored.iter().take(110) {
            // Simulate realistic descriptor viewpoint noise (8-18 bit flips)
            let flips = 8 + (rng.next_u32() % 11);
            desc_list.push(perturb_orb(&mut rng, &landmarks[lid].desc, flips));
            landmark_ids.push(lid as u32);
        }
        // Inject 18 outlier / dynamic descriptors
        for _ in 0..18 {
            desc_list.push([rng.next_u64(), rng.next_u64(), rng.next_u64(), rng.next_u64()]);
            landmark_ids.push(u32::MAX);
        }

        keyframes.push(KeyframeObs {
            kf_id: kf,
            pose_pos: pos,
            desc_list,
            landmark_ids,
        });
    }

    (landmarks, keyframes)
}
