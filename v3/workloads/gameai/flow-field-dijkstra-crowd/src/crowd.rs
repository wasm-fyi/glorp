use crate::field::{FlowField, GRID_CELLS, GRID_H, GRID_W, IMPASSABLE};
use core::arch::wasm32::*;
use glam::Vec2;
use libm::sqrtf;

pub const NUM_UNITS: usize = 512;

pub struct CrowdSim {
    pub px: Vec<f32>,
    pub py: Vec<f32>,
    pub vx: Vec<f32>,
    pub vy: Vec<f32>,
    pub max_speed: Vec<f32>,
    pub arrived: Vec<u8>,
    cell_head: Vec<i32>,
    unit_next: Vec<i32>,
}

impl CrowdSim {
    pub fn new() -> Self {
        Self {
            px: vec![0.0; NUM_UNITS],
            py: vec![0.0; NUM_UNITS],
            vx: vec![0.0; NUM_UNITS],
            vy: vec![0.0; NUM_UNITS],
            max_speed: vec![0.0; NUM_UNITS],
            arrived: vec![0; NUM_UNITS],
            cell_head: vec![-1; GRID_CELLS],
            unit_next: vec![-1; NUM_UNITS],
        }
    }

    pub fn spawn_squads(&mut self, field: &FlowField, seed: u64) {
        let mut s = seed;
        let mut spawned = 0usize;
        let mut attempt = 0usize;
        while spawned < NUM_UNITS && attempt < 20000 {
            attempt += 1;
            s = s.wrapping_add(0x9e3779b97f4a7c15);
            let mut z = s;
            z = (z ^ (z >> 30)).wrapping_mul(0xbf58476d1ce4e5b9);
            z = (z ^ (z >> 27)).wrapping_mul(0x94d049bb133111eb);
            z ^= z >> 31;

            // Spawn across left half / outer perimeter depending on seed
            let rx = 2.0 + ((z & 0xFFFF) as f32 / 65535.0) * 24.0;
            let ry = 2.0 + (((z >> 16) & 0xFFFF) as f32 / 65535.0) * 58.0;
            let cx = (rx as usize).min(GRID_W - 1);
            let cy = (ry as usize).min(GRID_H - 1);
            if field.cost[cy * GRID_W + cx] == IMPASSABLE {
                continue;
            }
            self.px[spawned] = rx;
            self.py[spawned] = ry;
            self.vx[spawned] = 0.0;
            self.vy[spawned] = 0.0;
            self.max_speed[spawned] = 3.2 + (((z >> 32) & 0xFF) as f32 / 255.0) * 1.4;
            self.arrived[spawned] = 0;
            spawned += 1;
        }
    }

    fn rebuild_spatial_hash(&mut self) {
        self.cell_head.fill(-1);
        for i in 0..NUM_UNITS {
            let cx = (self.px[i] as isize).clamp(0, (GRID_W - 1) as isize) as usize;
            let cy = (self.py[i] as isize).clamp(0, (GRID_H - 1) as isize) as usize;
            let cell = cy * GRID_W + cx;
            self.unit_next[i] = self.cell_head[cell];
            self.cell_head[cell] = i as i32;
        }
    }

    pub fn step(&mut self, field: &FlowField, goals: &[(usize, usize)], dt: f32) {
        self.rebuild_spatial_hash();

        let mut desired_vx = [0.0f32; NUM_UNITS];
        let mut desired_vy = [0.0f32; NUM_UNITS];

        for i in 0..NUM_UNITS {
            let pos = Vec2::new(self.px[i], self.py[i]);
            let mut near_goal = false;
            for &(gx, gy) in goals {
                let gpos = Vec2::new(gx as f32 + 0.5, gy as f32 + 0.5);
                if (pos - gpos).length_squared() < 3.2 {
                    near_goal = true;
                    break;
                }
            }
            if near_goal {
                self.arrived[i] = 1;
            }

            let flow_dir = field.sample_flow(pos);
            let mut sep = Vec2::ZERO;
            let mut align = Vec2::ZERO;
            let mut nbrs = 0u32;

            let cx = (pos.x as isize).clamp(0, (GRID_W - 1) as isize);
            let cy = (pos.y as isize).clamp(0, (GRID_H - 1) as isize);

            for dy in -1isize..=1 {
                for dx in -1isize..=1 {
                    let nx = cx + dx;
                    let ny = cy + dy;
                    if nx < 0 || ny < 0 || nx >= GRID_W as isize || ny >= GRID_H as isize {
                        continue;
                    }
                    let mut cur = self.cell_head[(ny as usize) * GRID_W + (nx as usize)];
                    while cur >= 0 {
                        let j = cur as usize;
                        cur = self.unit_next[j];
                        if j == i {
                            continue;
                        }
                        let diff = pos - Vec2::new(self.px[j], self.py[j]);
                        let d2 = diff.length_squared();
                        if d2 < 0.75 && d2 > 1e-6 {
                            let d = sqrtf(d2);
                            sep += diff * ((0.86 - d) / d);
                            align += Vec2::new(self.vx[j], self.vy[j]);
                            nbrs += 1;
                        }
                    }
                }
            }

            let spd = self.max_speed[i] * if self.arrived[i] != 0 { 0.25 } else { 1.0 };
            let mut steer = flow_dir * spd + sep * 2.6;
            if nbrs > 0 {
                steer += (align / (nbrs as f32)) * 0.22;
            }

            // Terrain speed damping
            let tx = (pos.x as usize).min(GRID_W - 1);
            let ty = (pos.y as usize).min(GRID_H - 1);
            let tcost = field.cost[ty * GRID_W + tx].max(1) as f32;
            let terrain_factor = (3.0 / tcost).clamp(0.45, 1.25);
            let target_v = steer * terrain_factor;

            desired_vx[i] = target_v.x;
            desired_vy[i] = target_v.y;
        }

        // Vectorized velocity blending and position integration using Wasm 3.0 relaxed-simd
        let v_dt = f32x4_splat(dt);
        let v_blend = f32x4_splat(0.32);
        let v_one_minus = f32x4_splat(0.68);
        let v_min_pos = f32x4_splat(1.1);
        let v_max_pos = f32x4_splat((GRID_W - 2) as f32);

        for chunk in (0..NUM_UNITS).step_by(4) {
            unsafe {
                let vx_cur = v128_load(self.vx.as_ptr().add(chunk) as *const v128);
                let vy_cur = v128_load(self.vy.as_ptr().add(chunk) as *const v128);
                let vx_des = v128_load(desired_vx.as_ptr().add(chunk) as *const v128);
                let vy_des = v128_load(desired_vy.as_ptr().add(chunk) as *const v128);

                let vx_new = f32x4_relaxed_madd(vx_des, v_blend, f32x4_mul(vx_cur, v_one_minus));
                let vy_new = f32x4_relaxed_madd(vy_des, v_blend, f32x4_mul(vy_cur, v_one_minus));

                let px_cur = v128_load(self.px.as_ptr().add(chunk) as *const v128);
                let py_cur = v128_load(self.py.as_ptr().add(chunk) as *const v128);

                let px_next = f32x4_relaxed_madd(vx_new, v_dt, px_cur);
                let py_next = f32x4_relaxed_madd(vy_new, v_dt, py_cur);

                let px_clamped = f32x4_relaxed_min(f32x4_relaxed_max(px_next, v_min_pos), v_max_pos);
                let py_clamped = f32x4_relaxed_min(f32x4_relaxed_max(py_next, v_min_pos), v_max_pos);

                v128_store(self.vx.as_mut_ptr().add(chunk) as *mut v128, vx_new);
                v128_store(self.vy.as_mut_ptr().add(chunk) as *mut v128, vy_new);
                v128_store(self.px.as_mut_ptr().add(chunk) as *mut v128, px_clamped);
                v128_store(self.py.as_mut_ptr().add(chunk) as *mut v128, py_clamped);
            }
        }

        // Resolve wall collisions by reverting/sliding out of impassable cells
        for i in 0..NUM_UNITS {
            let cx = (self.px[i] as usize).min(GRID_W - 1);
            let cy = (self.py[i] as usize).min(GRID_H - 1);
            if field.cost[cy * GRID_W + cx] == IMPASSABLE {
                self.px[i] -= self.vx[i] * dt * 1.25;
                self.py[i] -= self.vy[i] * dt * 1.25;
                self.vx[i] *= -0.25;
                self.vy[i] *= -0.25;
            }
        }
    }
}
