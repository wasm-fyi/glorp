#include "orca.h"
#include <math.h>

static int linear_program1(const OrcaLine *lines, int line_no, float radius,
                           Vec2 opt_velocity, int direction_opt, Vec2 *result) {
    float dot_product = v2_dot(lines[line_no].point, lines[line_no].direction);
    float discriminant = dot_product * dot_product + radius * radius - v2_abs_sq(lines[line_no].point);

    if (discriminant < 0.0f) {
        return 0;
    }

    float sqrt_discriminant = sqrtf(discriminant);
    float t_left = -dot_product - sqrt_discriminant;
    float t_right = -dot_product + sqrt_discriminant;

    for (int i = 0; i < line_no; ++i) {
        float denominator = v2_det(lines[line_no].direction, lines[i].direction);
        float numerator = v2_det(lines[i].direction, v2_sub(lines[line_no].point, lines[i].point));

        if (fabsf(denominator) <= ORCA_EPSILON) {
            if (numerator < 0.0f) {
                return 0;
            }
            continue;
        }

        float t = numerator / denominator;
        if (denominator >= 0.0f) {
            if (t < t_right) t_right = t;
        } else {
            if (t > t_left) t_left = t;
        }

        if (t_left > t_right) {
            return 0;
        }
    }

    float t;
    if (direction_opt) {
        t = (v2_dot(opt_velocity, lines[line_no].direction) > 0.0f) ? t_right : t_left;
    } else {
        t = v2_dot(lines[line_no].direction, v2_sub(opt_velocity, lines[line_no].point));
        if (t < t_left) t = t_left;
        else if (t > t_right) t = t_right;
    }

    *result = v2_add(lines[line_no].point, v2_scale(lines[line_no].direction, t));
    return 1;
}

int orca_solve_lp2(const OrcaLine *lines, int num_lines, float radius,
                   Vec2 opt_velocity, int direction_opt, Vec2 *result) {
    if (direction_opt) {
        *result = v2_scale(opt_velocity, radius);
    } else if (v2_abs_sq(opt_velocity) > radius * radius) {
        float inv_len = 1.0f / sqrtf(v2_abs_sq(opt_velocity));
        *result = v2_scale(opt_velocity, radius * inv_len);
    } else {
        *result = opt_velocity;
    }

    for (int i = 0; i < num_lines; ++i) {
        if (v2_det(lines[i].direction, v2_sub(lines[i].point, *result)) > 0.0f) {
            Vec2 temp_result = *result;
            if (!linear_program1(lines, i, radius, opt_velocity, direction_opt, result)) {
                *result = temp_result;
                return i;
            }
        }
    }
    return num_lines;
}

void orca_solve_lp3(const OrcaLine *lines, int num_lines, int num_obst_lines,
                    int begin_line, float radius, Vec2 *result) {
    float distance = 0.0f;
    OrcaLine proj_lines[MAX_ORCA_LINES];

    for (int i = begin_line; i < num_lines; ++i) {
        if (v2_det(lines[i].direction, v2_sub(lines[i].point, *result)) > distance) {
            int n_proj = 0;
            for (int k = 0; k < num_obst_lines && n_proj < MAX_ORCA_LINES; ++k) {
                proj_lines[n_proj++] = lines[k];
            }

            for (int j = num_obst_lines; j < i && n_proj < MAX_ORCA_LINES; ++j) {
                OrcaLine line;
                float determinant = v2_det(lines[i].direction, lines[j].direction);
                if (fabsf(determinant) <= ORCA_EPSILON) {
                    if (v2_dot(lines[i].direction, lines[j].direction) > 0.0f) {
                        continue;
                    }
                    line.point = v2_scale(v2_add(lines[i].point, lines[j].point), 0.5f);
                } else {
                    float s = v2_det(lines[j].direction, v2_sub(lines[i].point, lines[j].point)) / determinant;
                    line.point = v2_add(lines[i].point, v2_scale(lines[i].direction, s));
                }

                Vec2 d = v2_sub(lines[j].direction, lines[i].direction);
                float d2 = v2_abs_sq(d);
                if (d2 > ORCA_EPSILON * ORCA_EPSILON) {
                    line.direction = v2_scale(d, 1.0f / sqrtf(d2));
                } else {
                    line.direction = (Vec2){-lines[i].direction.y, lines[i].direction.x};
                }
                proj_lines[n_proj++] = line;
            }

            Vec2 temp_result = *result;
            Vec2 opt_dir = (Vec2){-lines[i].direction.y, lines[i].direction.x};
            if (orca_solve_lp2(proj_lines, n_proj, radius, opt_dir, 1, result) < n_proj) {
                *result = temp_result;
            }
            distance = v2_det(lines[i].direction, v2_sub(lines[i].point, *result));
        }
    }
}
