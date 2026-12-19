use crate::arena::TacticalArena;
use crate::raycast::{compute_firing_lane_score, compute_local_cover_mask, dda_los_occlusion};
use core::arch::wasm32::*;
use glam::Vec2;

#[derive(Clone, Copy)]
pub struct EvaluatedCover {
    pub gx: u16,
    pub gy: u16,
    pub cover_mask: u16,
    pub total_score: f32,
    pub cover_score: f32,
    pub flank_score: f32,
    pub firing_score: f32,
}

/// Evaluates 4 candidate positions in parallel using Wasm 3.0 relaxed SIMD (`f32x4_relaxed_madd`,
/// `f32x4_relaxed_min`, `f32x4_relaxed_max`, `i32x4_relaxed_laneselect`).
#[inline]
unsafe fn score_batch_relaxed_simd(
    cover_vals: [f32; 4],
    firing_vals: [f32; 4],
    flank_vals: [f32; 4],
    dist_vals: [f32; 4],
    elev_vals: [f32; 4],
    ally_pen_vals: [f32; 4],
    obj_vals: [f32; 4],
) -> [f32; 4] {
    let v_cover = v128_load(cover_vals.as_ptr() as *const v128);
    let v_fire = v128_load(firing_vals.as_ptr() as *const v128);
    let v_flank = v128_load(flank_vals.as_ptr() as *const v128);
    let v_dist = v128_load(dist_vals.as_ptr() as *const v128);
    let v_elev = v128_load(elev_vals.as_ptr() as *const v128);
    let v_ally = v128_load(ally_pen_vals.as_ptr() as *const v128);
    let v_obj = v128_load(obj_vals.as_ptr() as *const v128);

    let w_cover = f32x4_splat(2.65);
    let w_fire = f32x4_splat(1.75);
    let w_flank = f32x4_splat(1.45);
    let w_dist = f32x4_splat(1.20);
    let w_elev = f32x4_splat(0.55);
    let w_obj = f32x4_splat(0.80);
    let w_ally = f32x4_splat(-0.95);

    // Relaxed FMA chain accumulating tactical utility components
    let mut acc = f32x4_mul(v_cover, w_cover);
    acc = f32x4_relaxed_madd(v_fire, w_fire, acc);
    acc = f32x4_relaxed_madd(v_flank, w_flank, acc);
    acc = f32x4_relaxed_madd(v_dist, w_dist, acc);
    acc = f32x4_relaxed_madd(v_elev, w_elev, acc);
    acc = f32x4_relaxed_madd(v_obj, w_obj, acc);
    acc = f32x4_relaxed_madd(v_ally, w_ally, acc);

    // Clamp scores to [0.0, 20.0] and apply bonus for strong cover+firing synergy
    let lo = f32x4_splat(0.0);
    let hi = f32x4_splat(20.0);
    let clamped = f32x4_relaxed_min(f32x4_relaxed_max(acc, lo), hi);

    let synergy_mask = f32x4_gt(f32x4_min(v_cover, v_fire), f32x4_splat(0.55));
    let boosted = f32x4_add(clamped, f32x4_splat(0.75));
    let final_v = i32x4_relaxed_laneselect(boosted, clamped, synergy_mask);

    let mut out = [0.0f32; 4];
    v128_store(out.as_mut_ptr() as *mut v128, final_v);
    out
}

pub fn evaluate_tactical_candidates(arena: &mut TacticalArena) -> Vec<EvaluatedCover> {
    let n = arena.candidates.len();
    let mut cover_scores = vec![0.0f32; n];
    let mut firing_scores = vec![0.0f32; n];
    let mut flank_scores = vec![0.0f32; n];
    let mut dist_scores = vec![0.0f32; n];
    let mut elev_scores = vec![0.0f32; n];
    let mut ally_penalties = vec![0.0f32; n];
    let mut obj_scores = vec![0.0f32; n];

    for i in 0..n {
        let pos = arena.candidates[i].pos;
        let (mask, half_cnt) = compute_local_cover_mask(arena, pos);
        arena.candidates[i].cover_mask = mask;

        let mut total_lethality = 0.0f32;
        let mut weighted_cover = 0.0f32;
        let mut weighted_fire = 0.0f32;
        let mut weighted_flank = 0.0f32;
        let mut weighted_dist = 0.0f32;

        for threat in &arena.threats {
            let to_pos = pos - threat.pos;
            let dist = to_pos.length().max(0.5);
            let dir_from_threat = to_pos / dist;

            // Threat incoming sector relative to candidate
            let incoming = (-dir_from_threat).y.atan2((-dir_from_threat).x);
            let sector_f = (incoming.rem_euclid(std::f32::consts::TAU) / std::f32::consts::TAU) * 16.0;
            let s0 = (sector_f.round() as u16) & 15;
            let s_prev = (s0 + 15) & 15;
            let s_next = (s0 + 1) & 15;

            let local_shield: f32 = if (mask & (1u16 << s0)) != 0 {
                0.90
            } else if ((mask & (1u16 << s_prev)) != 0) || ((mask & (1u16 << s_next)) != 0) {
                0.60
            } else {
                0.0
            };

            let (los_full, los_half, hit_dist) = dda_los_occlusion(arena, pos, threat.pos);
            let ray_cover = if los_full {
                if hit_dist < 2.2 { 1.0 } else { 0.72 }
            } else if los_half {
                0.55
            } else {
                0.0
            };

            let cov = local_shield.max(ray_cover) - (half_cnt as f32) * 0.015;
            let fire = compute_firing_lane_score(arena, pos, threat.pos);

            // Flank angle: +1.0 when behind threat's facing vector, 0.0 directly in front
            let facing_dot = dir_from_threat.dot(threat.facing);
            let flank = (0.5 - 0.5 * facing_dot).clamp(0.0, 1.0);

            // Optimal engagement distance band bell curve around threat.opt_range
            let diff = (dist - threat.opt_range) / 8.5;
            let dist_fit = (-diff * diff).exp();

            let w = threat.lethality;
            weighted_cover += cov * w;
            weighted_fire += fire * w;
            weighted_flank += flank * w;
            weighted_dist += dist_fit * w;
            total_lethality += w;
        }

        let inv_w = if total_lethality > 0.0 {
            1.0 / total_lethality
        } else {
            1.0
        };
        cover_scores[i] = (weighted_cover * inv_w).clamp(0.0, 1.0);
        firing_scores[i] = (weighted_fire * inv_w).clamp(0.0, 1.0);
        flank_scores[i] = (weighted_flank * inv_w).clamp(0.0, 1.0);
        dist_scores[i] = (weighted_dist * inv_w).clamp(0.0, 1.0);
        elev_scores[i] = arena.candidates[i].elevation * 0.5;

        // Penalize clustering too close to allies
        let mut min_ally_d2 = 1e9f32;
        for &ally in &arena.allies {
            let d2 = pos.distance_squared(ally);
            if d2 < min_ally_d2 {
                min_ally_d2 = d2;
            }
        }
        ally_penalties[i] = if min_ally_d2 < 16.0 {
            (16.0 - min_ally_d2) / 16.0
        } else {
            0.0
        };

        let obj_d = pos.distance(arena.objective);
        obj_scores[i] = (1.0 - (obj_d / 45.0)).clamp(0.0, 1.0);
    }

    let mut results = Vec::with_capacity(n);
    let mut i = 0;
    while i + 4 <= n {
        let totals = unsafe {
            score_batch_relaxed_simd(
                [cover_scores[i], cover_scores[i + 1], cover_scores[i + 2], cover_scores[i + 3]],
                [firing_scores[i], firing_scores[i + 1], firing_scores[i + 2], firing_scores[i + 3]],
                [flank_scores[i], flank_scores[i + 1], flank_scores[i + 2], flank_scores[i + 3]],
                [dist_scores[i], dist_scores[i + 1], dist_scores[i + 2], dist_scores[i + 3]],
                [elev_scores[i], elev_scores[i + 1], elev_scores[i + 2], elev_scores[i + 3]],
                [ally_penalties[i], ally_penalties[i + 1], ally_penalties[i + 2], ally_penalties[i + 3]],
                [obj_scores[i], obj_scores[i + 1], obj_scores[i + 2], obj_scores[i + 3]],
            )
        };
        for lane in 0..4 {
            let c = &arena.candidates[i + lane];
            results.push(EvaluatedCover {
                gx: c.gx,
                gy: c.gy,
                cover_mask: c.cover_mask,
                total_score: totals[lane],
                cover_score: cover_scores[i + lane],
                flank_score: flank_scores[i + lane],
                firing_score: firing_scores[i + lane],
            });
        }
        i += 4;
    }

    if i < n {
        let mut c4 = [0.0f32; 4];
        let mut f4 = [0.0f32; 4];
        let mut k4 = [0.0f32; 4];
        let mut d4 = [0.0f32; 4];
        let mut e4 = [0.0f32; 4];
        let mut a4 = [0.0f32; 4];
        let mut o4 = [0.0f32; 4];
        let rem = n - i;
        for lane in 0..rem {
            c4[lane] = cover_scores[i + lane];
            f4[lane] = firing_scores[i + lane];
            k4[lane] = flank_scores[i + lane];
            d4[lane] = dist_scores[i + lane];
            e4[lane] = elev_scores[i + lane];
            a4[lane] = ally_penalties[i + lane];
            o4[lane] = obj_scores[i + lane];
        }
        let totals = unsafe { score_batch_relaxed_simd(c4, f4, k4, d4, e4, a4, o4) };
        for lane in 0..rem {
            let c = &arena.candidates[i + lane];
            results.push(EvaluatedCover {
                gx: c.gx,
                gy: c.gy,
                cover_mask: c.cover_mask,
                total_score: totals[lane],
                cover_score: cover_scores[i + lane],
                flank_score: flank_scores[i + lane],
                firing_score: firing_scores[i + lane],
            });
        }
    }

    results.sort_by(|a, b| {
        b.total_score
            .total_cmp(&a.total_score)
            .then_with(|| a.gx.cmp(&b.gx))
            .then_with(|| a.gy.cmp(&b.gy))
    });
    results
}

/// Selects a spatially dispersed squad cover assignment (minimum 4-cell spacing).
pub fn assign_squad_cover(ranked: &[EvaluatedCover], squad_size: usize) -> Vec<EvaluatedCover> {
    let mut picked = Vec::with_capacity(squad_size);
    for cand in ranked {
        let cp = Vec2::new(cand.gx as f32, cand.gy as f32);
        let too_close = picked
            .iter()
            .any(|p: &EvaluatedCover| Vec2::new(p.gx as f32, p.gy as f32).distance_squared(cp) < 16.0);
        if !too_close {
            picked.push(*cand);
            if picked.len() == squad_size {
                break;
            }
        }
    }
    picked
}
