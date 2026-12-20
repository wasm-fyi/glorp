#include "harmonic.hpp"
#include <math.h>

static float sample_phi_bilinear(const HarmonicGrid &grid, float x, float y) {
    if (x < 0.0f) x = 0.0f;
    if (y < 0.0f) y = 0.0f;
    if (x > static_cast<float>(GRID_W - 2)) x = static_cast<float>(GRID_W - 2);
    if (y > static_cast<float>(GRID_H - 2)) y = static_cast<float>(GRID_H - 2);

    int ix = static_cast<int>(x);
    int iy = static_cast<int>(y);
    float fx = x - static_cast<float>(ix);
    float fy = y - static_cast<float>(iy);

    int idx = iy * GRID_W + ix;
    float p00 = grid.phi[idx];
    float p10 = grid.phi[idx + 1];
    float p01 = grid.phi[idx + GRID_W];
    float p11 = grid.phi[idx + GRID_W + 1];

    float top = p00 + fx * (p10 - p00);
    float bot = p01 + fx * (p11 - p01);
    return top + fy * (bot - top);
}

static void compute_descent_dir(const HarmonicGrid &grid, float x, float y, float *dx_out, float *dy_out) {
    const float h = 0.35f;
    float gx = (sample_phi_bilinear(grid, x + h, y) - sample_phi_bilinear(grid, x - h, y)) / (2.0f * h);
    float gy = (sample_phi_bilinear(grid, x, y + h) - sample_phi_bilinear(grid, x, y - h)) / (2.0f * h);

    float nx = -gx;
    float ny = -gy;
    float norm = sqrtf(nx * nx + ny * ny);
    if (norm > 1e-12f) {
        *dx_out = nx / norm;
        *dy_out = ny / norm;
    } else {
        /* Fallback toward goal if gradient is numerically below float32 epsilon far inside deep trap */
        float vx = static_cast<float>(grid.goal_x) - x;
        float vy = static_cast<float>(grid.goal_y) - y;
        float vn = sqrtf(vx * vx + vy * vy);
        *dx_out = vn > 1e-6f ? vx / vn : 0.0f;
        *dy_out = vn > 1e-6f ? vy / vn : 0.0f;
    }
}

NavResult navigate_harmonic_path(const HarmonicGrid &grid, float start_x, float start_y, int max_steps) {
    NavResult res{};
    float x = start_x;
    float y = start_y;
    const float ds = 0.35f;
    float path_len = 0.0f;
    int step = 0;

    for (step = 0; step < max_steps; ++step) {
        float gx = static_cast<float>(grid.goal_x) - x;
        float gy = static_cast<float>(grid.goal_y) - y;
        if (gx * gx + gy * gy <= 2.25f) {
            res.reached_goal = 1;
            break;
        }

        /* RK2 / midpoint gradient streamline integration */
        float d1x, d1y, d2x, d2y;
        compute_descent_dir(grid, x, y, &d1x, &d1y);
        float mx = x + 0.5f * ds * d1x;
        float my = y + 0.5f * ds * d1y;
        compute_descent_dir(grid, mx, my, &d2x, &d2y);

        float step_x = ds * d2x;
        float step_y = ds * d2y;
        x += step_x;
        y += step_y;
        path_len += sqrtf(step_x * step_x + step_y * step_y);
    }

    res.final_x = x;
    res.final_y = y;
    res.path_len = path_len;
    res.final_phi = sample_phi_bilinear(grid, x, y);
    res.steps_taken = step;
    return res;
}
