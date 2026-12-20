use alloc::vec::Vec;
use glam::Vec2;
use libm::sqrtf;

use crate::orca_types::{det, sqr, OrcaLine, RVO_EPSILON};

/// 1D LP: minimize ||v - opt_velocity|| subject to v on `lines[line_no]`,
/// ||v|| <= radius, and all prior constraints `0..line_no`.
pub fn linear_program_1(
    lines: &[OrcaLine],
    line_no: usize,
    radius: f32,
    opt_velocity: Vec2,
    direction_opt: bool,
    result: &mut Vec2,
) -> bool {
    let line = lines[line_no];
    let dot_product = line.point.dot(line.dir);
    let discriminant = sqr(dot_product) + sqr(radius) - line.point.length_squared();

    if discriminant < 0.0 {
        return false;
    }

    let sqrt_disc = sqrtf(discriminant);
    let mut t_left = -dot_product - sqrt_disc;
    let mut t_right = -dot_product + sqrt_disc;

    for prev in &lines[..line_no] {
        let denom = det(line.dir, prev.dir);
        let numer = det(prev.dir, line.point - prev.point);

        if denom.abs() <= RVO_EPSILON {
            if numer < 0.0 {
                return false;
            }
            continue;
        }

        let t = numer / denom;
        if denom >= 0.0 {
            if t < t_right {
                t_right = t;
            }
        } else if t > t_left {
            t_left = t;
        }

        if t_left > t_right {
            return false;
        }
    }

    if direction_opt {
        if opt_velocity.dot(line.dir) > 0.0 {
            *result = line.point + line.dir * t_right;
        } else {
            *result = line.point + line.dir * t_left;
        }
    } else {
        let t = line.dir.dot(opt_velocity - line.point);
        if t < t_left {
            *result = line.point + line.dir * t_left;
        } else if t > t_right {
            *result = line.point + line.dir * t_right;
        } else {
            *result = line.point + line.dir * t;
        }
    }

    true
}

/// 2D LP over `lines` within disk `||v|| <= radius`.
/// Returns `Ok(())` on feasibility, or `Err(failed_line_index)`.
pub fn linear_program_2(
    lines: &[OrcaLine],
    radius: f32,
    opt_velocity: Vec2,
    direction_opt: bool,
    result: &mut Vec2,
) -> Result<(), usize> {
    if direction_opt {
        *result = opt_velocity * radius;
    } else if opt_velocity.length_squared() > sqr(radius) {
        *result = opt_velocity.normalize_or_zero() * radius;
    } else {
        *result = opt_velocity;
    }

    for (i, line) in lines.iter().enumerate() {
        if det(line.dir, line.point - *result) > 0.0 {
            let temp_result = *result;
            if !linear_program_1(lines, i, radius, opt_velocity, direction_opt, result) {
                *result = temp_result;
                return Err(i);
            }
        }
    }

    Ok(())
}

/// 3D slack LP fallback when `linear_program_2` fails at `begin_line`:
/// minimizes maximum constraint violation across all lines.
pub fn linear_program_3(
    lines: &[OrcaLine],
    num_obst_lines: usize,
    begin_line: usize,
    radius: f32,
    result: &mut Vec2,
) {
    let mut distance = 0.0f32;
    let mut proj_lines: Vec<OrcaLine> = Vec::with_capacity(lines.len());

    for i in begin_line..lines.len() {
        if det(lines[i].dir, lines[i].point - *result) > distance {
            proj_lines.clear();
            for j in 0..num_obst_lines {
                proj_lines.push(lines[j]);
            }

            for j in num_obst_lines..i {
                let determinant = det(lines[i].dir, lines[j].dir);
                let point = if determinant.abs() <= RVO_EPSILON {
                    if lines[i].dir.dot(lines[j].dir) > 0.0 {
                        continue;
                    }
                    0.5 * (lines[i].point + lines[j].point)
                } else {
                    lines[i].point
                        + lines[i].dir
                            * (det(lines[j].dir, lines[i].point - lines[j].point) / determinant)
                };
                let dir = (lines[j].dir - lines[i].dir).normalize_or_zero();
                proj_lines.push(OrcaLine { point, dir });
            }

            let temp_result = *result;
            let opt_dir = Vec2::new(-lines[i].dir.y, lines[i].dir.x);
            if linear_program_2(&proj_lines, radius, opt_dir, true, result).is_err() {
                *result = temp_result;
            }
            distance = det(lines[i].dir, lines[i].point - *result);
        }
    }
}
