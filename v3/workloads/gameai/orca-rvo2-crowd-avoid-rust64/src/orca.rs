use glam::Vec2;
use libm::sqrtf;

use crate::lp::{linear_program_2, linear_program_3};
use crate::orca_types::{det, left_of, sqr, Agent, Obstacle, OrcaLine, RVO_EPSILON};

/// Computes agent's optimal collision-free `new_vel` using ORCA half-planes
/// from nearby static obstacles and dynamic agents.
pub fn compute_new_velocity(agent: &mut Agent, agents: &[Agent], obstacles: &[Obstacle], dt: f32) {
    agent.orca_lines.clear();

    let inv_time_horizon_obst = 1.0 / agent.time_horizon_obst;

    // 1. Static obstacle ORCA half-planes (never reciprocated -> full responsibility).
    for &(_, obst_idx) in &agent.obst_neighbors {
        let o1 = &obstacles[obst_idx];
        let o2 = &obstacles[o1.next];

        let rel_pos1 = o1.point - agent.pos;
        let rel_pos2 = o2.point - agent.pos;

        // Check if obstacle segment is already covered by an existing ORCA line.
        let mut already_covered = false;
        for line in &agent.orca_lines {
            let d1 = det(inv_time_horizon_obst * rel_pos1 - line.point, line.dir);
            let d2 = det(inv_time_horizon_obst * rel_pos2 - line.point, line.dir);
            if d1 - inv_time_horizon_obst * agent.radius >= -RVO_EPSILON
                && d2 - inv_time_horizon_obst * agent.radius >= -RVO_EPSILON
            {
                already_covered = true;
                break;
            }
        }
        if already_covered {
            continue;
        }

        let dist_sq1 = rel_pos1.length_squared();
        let dist_sq2 = rel_pos2.length_squared();
        let radius_sq = sqr(agent.radius);

        let obst_vec = o2.point - o1.point;
        let obst_len_sq = obst_vec.length_squared().max(1e-12);
        let s = (-rel_pos1.dot(obst_vec)) / obst_len_sq;
        let dist_sq_line = (-rel_pos1 - obst_vec * s).length_squared();

        if s < 0.0 && dist_sq1 <= radius_sq {
            if o1.is_convex {
                let dir = Vec2::new(-rel_pos1.y, rel_pos1.x).normalize_or_zero();
                agent.orca_lines.push(OrcaLine {
                    point: Vec2::ZERO,
                    dir,
                });
            }
            continue;
        } else if s > 1.0 && dist_sq2 <= radius_sq {
            if o2.is_convex && det(rel_pos2, o2.unit_dir) >= 0.0 {
                let dir = Vec2::new(-rel_pos2.y, rel_pos2.x).normalize_or_zero();
                agent.orca_lines.push(OrcaLine {
                    point: Vec2::ZERO,
                    dir,
                });
            }
            continue;
        } else if (0.0..=1.0).contains(&s) && dist_sq_line <= radius_sq {
            agent.orca_lines.push(OrcaLine {
                point: Vec2::ZERO,
                dir: -o1.unit_dir,
            });
            continue;
        }

        // Not colliding: compute Velocity Obstacle legs from cutoff circles.
        let mut left_leg_dir: Vec2;
        let mut right_leg_dir: Vec2;

        if s < 0.0 && dist_sq_line <= radius_sq {
            if !o1.is_convex {
                continue;
            }
            let leg1 = sqrtf((dist_sq1 - radius_sq).max(0.0));
            left_leg_dir = Vec2::new(
                rel_pos1.x * leg1 - rel_pos1.y * agent.radius,
                rel_pos1.x * agent.radius + rel_pos1.y * leg1,
            ) / dist_sq1;
            right_leg_dir = Vec2::new(
                rel_pos1.x * leg1 + rel_pos1.y * agent.radius,
                -rel_pos1.x * agent.radius + rel_pos1.y * leg1,
            ) / dist_sq1;
        } else if s > 1.0 && dist_sq_line <= radius_sq {
            if !o2.is_convex {
                continue;
            }
            let leg2 = sqrtf((dist_sq2 - radius_sq).max(0.0));
            left_leg_dir = Vec2::new(
                rel_pos2.x * leg2 - rel_pos2.y * agent.radius,
                rel_pos2.x * agent.radius + rel_pos2.y * leg2,
            ) / dist_sq2;
            right_leg_dir = Vec2::new(
                rel_pos2.x * leg2 + rel_pos2.y * agent.radius,
                -rel_pos2.x * agent.radius + rel_pos2.y * leg2,
            ) / dist_sq2;
        } else {
            if o1.is_convex {
                let leg1 = sqrtf((dist_sq1 - radius_sq).max(0.0));
                left_leg_dir = Vec2::new(
                    rel_pos1.x * leg1 - rel_pos1.y * agent.radius,
                    rel_pos1.x * agent.radius + rel_pos1.y * leg1,
                ) / dist_sq1;
            } else {
                left_leg_dir = -o1.unit_dir;
            }
            if o2.is_convex {
                let leg2 = sqrtf((dist_sq2 - radius_sq).max(0.0));
                right_leg_dir = Vec2::new(
                    rel_pos2.x * leg2 + rel_pos2.y * agent.radius,
                    -rel_pos2.x * agent.radius + rel_pos2.y * leg2,
                ) / dist_sq2;
            } else {
                right_leg_dir = o1.unit_dir;
            }
        }

        let left_neighbor = &obstacles[o1.prev];
        let mut is_left_leg_foreign = false;
        let mut is_right_leg_foreign = false;

        if o1.is_convex && det(left_leg_dir, -left_neighbor.unit_dir) >= 0.0 {
            left_leg_dir = -left_neighbor.unit_dir;
            is_left_leg_foreign = true;
        }
        if o2.is_convex && det(right_leg_dir, o2.unit_dir) <= 0.0 {
            right_leg_dir = o2.unit_dir;
            is_right_leg_foreign = true;
        }

        let left_cutoff = inv_time_horizon_obst * (o1.point - agent.pos);
        let right_cutoff = inv_time_horizon_obst * (o2.point - agent.pos);
        let cutoff_vec = right_cutoff - left_cutoff;

        let t = if o1.id == o2.id {
            0.5
        } else {
            ((agent.vel - left_cutoff).dot(cutoff_vec)) / cutoff_vec.length_squared().max(1e-12)
        };
        let t_left = (agent.vel - left_cutoff).dot(left_leg_dir);
        let t_right = (agent.vel - right_cutoff).dot(right_leg_dir);

        if (t < 0.0 && t_left < 0.0) || (o1.id == o2.id && t_left < 0.0 && t_right < 0.0) {
            let unit_w = (agent.vel - left_cutoff).normalize_or_zero();
            let dir = Vec2::new(unit_w.y, -unit_w.x);
            let point = left_cutoff + agent.radius * inv_time_horizon_obst * unit_w;
            agent.orca_lines.push(OrcaLine { point, dir });
            continue;
        } else if t > 1.0 && t_right < 0.0 {
            let unit_w = (agent.vel - right_cutoff).normalize_or_zero();
            let dir = Vec2::new(unit_w.y, -unit_w.x);
            let point = right_cutoff + agent.radius * inv_time_horizon_obst * unit_w;
            agent.orca_lines.push(OrcaLine { point, dir });
            continue;
        }

        let dist_sq_cutoff = if t < 0.0 || t > 1.0 || o1.id == o2.id {
            f32::INFINITY
        } else {
            (agent.vel - (left_cutoff + cutoff_vec * t)).length_squared()
        };
        let dist_sq_left = if t_left < 0.0 {
            f32::INFINITY
        } else {
            (agent.vel - (left_cutoff + left_leg_dir * t_left)).length_squared()
        };
        let dist_sq_right = if t_right < 0.0 {
            f32::INFINITY
        } else {
            (agent.vel - (right_cutoff + right_leg_dir * t_right)).length_squared()
        };

        if dist_sq_cutoff <= dist_sq_left && dist_sq_cutoff <= dist_sq_right {
            let dir = -o1.unit_dir;
            let point = left_cutoff + agent.radius * inv_time_horizon_obst * Vec2::new(-dir.y, dir.x);
            agent.orca_lines.push(OrcaLine { point, dir });
        } else if dist_sq_left <= dist_sq_right {
            if is_left_leg_foreign {
                continue;
            }
            let dir = left_leg_dir;
            let point = left_cutoff + agent.radius * inv_time_horizon_obst * Vec2::new(-dir.y, dir.x);
            agent.orca_lines.push(OrcaLine { point, dir });
        } else {
            if is_right_leg_foreign {
                continue;
            }
            let dir = -right_leg_dir;
            let point = right_cutoff + agent.radius * inv_time_horizon_obst * Vec2::new(-dir.y, dir.x);
            agent.orca_lines.push(OrcaLine { point, dir });
        }
    }

    let num_obst_lines = agent.orca_lines.len();
    let inv_time_horizon = 1.0 / agent.time_horizon;

    // 2. Agent-agent reciprocal ORCA half-planes (50/50 split of responsibility).
    for &(_, other_idx) in &agent.agent_neighbors {
        let other = &agents[other_idx];
        let rel_pos = other.pos - agent.pos;
        let rel_vel = agent.vel - other.vel;
        let dist_sq = rel_pos.length_squared();
        let combined_radius = agent.radius + other.radius;
        let combined_radius_sq = sqr(combined_radius);

        let u: Vec2;
        let dir: Vec2;

        if dist_sq > combined_radius_sq {
            let w = rel_vel - inv_time_horizon * rel_pos;
            let w_len_sq = w.length_squared();
            let dot_product1 = w.dot(rel_pos);

            if dot_product1 < 0.0 && sqr(dot_product1) > combined_radius_sq * w_len_sq {
                // Project onto cutoff circle.
                let w_len = sqrtf(w_len_sq);
                let unit_w = if w_len > 1e-9 { w / w_len } else { Vec2::X };
                dir = Vec2::new(unit_w.y, -unit_w.x);
                u = (combined_radius * inv_time_horizon - w_len) * unit_w;
            } else {
                // Project onto Velocity Obstacle legs.
                let leg = sqrtf((dist_sq - combined_radius_sq).max(0.0));
                if det(rel_pos, w) > 0.0 {
                    dir = Vec2::new(
                        rel_pos.x * leg - rel_pos.y * combined_radius,
                        rel_pos.x * combined_radius + rel_pos.y * leg,
                    ) / dist_sq;
                } else {
                    dir = -Vec2::new(
                        rel_pos.x * leg + rel_pos.y * combined_radius,
                        -rel_pos.x * combined_radius + rel_pos.y * leg,
                    ) / dist_sq;
                }
                let dot_product2 = rel_vel.dot(dir);
                u = dot_product2 * dir - rel_vel;
            }
        } else {
            // Collision recovery: separate over single time step `dt`.
            let inv_dt = 1.0 / dt;
            let w = rel_vel - inv_dt * rel_pos;
            let w_len = w.length();
            let unit_w = if w_len > 1e-9 {
                w / w_len
            } else {
                Vec2::new(1.0, 0.0)
            };
            dir = Vec2::new(unit_w.y, -unit_w.x);
            u = (combined_radius * inv_dt - w_len) * unit_w;
        }

        let point = agent.vel + 0.5 * u;
        agent.orca_lines.push(OrcaLine { point, dir });
    }

    let mut new_vel = agent.new_vel;
    if let Err(line_fail) =
        linear_program_2(&agent.orca_lines, agent.max_speed, agent.pref_vel, false, &mut new_vel)
    {
        linear_program_3(
            &agent.orca_lines,
            num_obst_lines,
            line_fail,
            agent.max_speed,
            &mut new_vel,
        );
    }
    agent.new_vel = new_vel;
}

/// Finalizes obstacle polygon topology (unit_dir + vertex convexity) after adding polygon vertices.
pub fn process_obstacles(obstacles: &mut [Obstacle]) {
    let n = obstacles.len();
    for i in 0..n {
        let next = obstacles[i].next;
        let prev = obstacles[i].prev;
        let p_cur = obstacles[i].point;
        let p_next = obstacles[next].point;
        let p_prev = obstacles[prev].point;
        obstacles[i].unit_dir = (p_next - p_cur).normalize_or_zero();
        obstacles[i].is_convex = left_of(p_prev, p_cur, p_next) >= 0.0;
    }
}
