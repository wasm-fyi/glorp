#include "wave_grid.hpp"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>

void* operator new(size_t s) { return glorp_malloc(s); }
void* operator new[](size_t s) { return glorp_malloc(s); }
void operator delete(void* p) noexcept { glorp_free(p); }
void operator delete[](void* p) noexcept { glorp_free(p); }
void operator delete(void* p, size_t) noexcept { glorp_free(p); }
void operator delete[](void* p, size_t) noexcept { glorp_free(p); }

WaveHeightfield::WaveHeightfield() {
    prev_ = new double[CELLS];
    curr_ = new double[CELLS];
    next_ = new double[CELLS];
    speed2_ = new double[CELLS];
    damping_ = new double[CELLS];
    solid_mask_ = new uint64_t[MASK_WORDS];
}

WaveHeightfield::~WaveHeightfield() {
    delete[] prev_;
    delete[] curr_;
    delete[] next_;
    delete[] speed2_;
    delete[] damping_;
    delete[] solid_mask_;
}

void WaveHeightfield::reset(double base_c, double sponge_strength) {
    memset(prev_, 0, sizeof(double) * CELLS);
    memset(curr_, 0, sizeof(double) * CELLS);
    memset(next_, 0, sizeof(double) * CELLS);
    memset(solid_mask_, 0, sizeof(uint64_t) * MASK_WORDS);

    const double c2 = base_c * base_c;
    const int rim = 8;
    for (int y = 0; y < N; ++y) {
        for (int x = 0; x < N; ++x) {
            const int i = idx(x, y);
            speed2_[i] = c2;

            int dist_edge = x;
            if (N - 1 - x < dist_edge) dist_edge = N - 1 - x;
            if (y < dist_edge) dist_edge = y;
            if (N - 1 - y < dist_edge) dist_edge = N - 1 - y;

            double damp = 0.0025;
            if (dist_edge < rim) {
                double s = double(rim - dist_edge) / double(rim);
                damp += sponge_strength * s * s;
            }
            damping_[i] = damp;
        }
    }
}

void WaveHeightfield::set_solid(int x, int y, bool solid) {
    if (x < 0 || x >= N || y < 0 || y >= N) return;
    const int i = idx(x, y);
    const int w = i >> 6;
    const uint64_t bit = 1ULL << (i & 63);
    if (solid) {
        solid_mask_[w] |= bit;
        prev_[i] = 0.0;
        curr_[i] = 0.0;
        next_[i] = 0.0;
    } else {
        solid_mask_[w] &= ~bit;
    }
}

bool WaveHeightfield::is_solid(int x, int y) const {
    if (x < 0 || x >= N || y < 0 || y >= N) return true;
    const int i = idx(x, y);
    return (solid_mask_[i >> 6] & (1ULL << (i & 63))) != 0ULL;
}

void WaveHeightfield::add_double_slit_barrier(int wall_x, int slit1_y, int slit2_y, int half_width) {
    for (int y = 0; y < N; ++y) {
        bool in_slit1 = (y >= slit1_y - half_width && y <= slit1_y + half_width);
        bool in_slit2 = (y >= slit2_y - half_width && y <= slit2_y + half_width);
        if (!in_slit1 && !in_slit2) {
            set_solid(wall_x, y, true);
            set_solid(wall_x + 1, y, true);
        }
    }
}

void WaveHeightfield::add_solid_disk(double cx, double cy, double radius) {
    const double r2 = radius * radius;
    for (int y = 0; y < N; ++y) {
        const double dy = double(y) - cy;
        for (int x = 0; x < N; ++x) {
            const double dx = double(x) - cx;
            if (dx * dx + dy * dy <= r2) {
                set_solid(x, y, true);
            }
        }
    }
}

void WaveHeightfield::add_refractive_lens(double cx, double cy, double radius, double speed_scale) {
    const double r2 = radius * radius;
    for (int y = 0; y < N; ++y) {
        const double dy = double(y) - cy;
        for (int x = 0; x < N; ++x) {
            const double dx = double(x) - cx;
            const double d2 = dx * dx + dy * dy;
            if (d2 < r2) {
                // Smooth parabolic bathymetry lens slowing wave propagation inside the shallows
                const double w = 1.0 - d2 / r2;
                const double factor = 1.0 - (1.0 - speed_scale) * w;
                speed2_[idx(x, y)] *= (factor * factor);
            }
        }
    }
}

void WaveHeightfield::inject_droplet(double cx, double cy, double radius, double amp) {
    const double r2 = radius * radius;
    for (int y = 1; y < N - 1; ++y) {
        const double dy = double(y) - cy;
        for (int x = 1; x < N - 1; ++x) {
            if (is_solid(x, y)) continue;
            const double dx = double(x) - cx;
            const double d2 = dx * dx + dy * dy;
            if (d2 < r2) {
                const double s = 1.0 - d2 / r2;
                const double pulse = amp * s * s;
                const int i = idx(x, y);
                curr_[i] += pulse;
                prev_[i] += pulse * 0.92;
            }
        }
    }
}

void WaveHeightfield::inject_line_emitter(int x, int y0, int y1, double val) {
    if (x <= 0 || x >= N - 1) return;
    for (int y = y0; y <= y1; ++y) {
        if (y > 0 && y < N - 1 && !is_solid(x, y)) {
            curr_[idx(x, y)] = val;
        }
    }
}

void WaveHeightfield::step(double dt, double dx) {
    const double inv_dx2 = 1.0 / (dx * dx);
    const double dt2 = dt * dt;

    for (int y = 1; y < N - 1; ++y) {
        for (int x = 1; x < N - 1; ++x) {
            const int i = idx(x, y);
            if (is_solid(x, y)) {
                next_[i] = 0.0;
                continue;
            }

            const double uc = curr_[i];
            // Neumann reflective boundary against adjacent solid cells
            const double uL = is_solid(x - 1, y) ? uc : curr_[idx(x - 1, y)];
            const double uR = is_solid(x + 1, y) ? uc : curr_[idx(x + 1, y)];
            const double uD = is_solid(x, y - 1) ? uc : curr_[idx(x, y - 1)];
            const double uU = is_solid(x, y + 1) ? uc : curr_[idx(x, y + 1)];

            const double lap = (uL + uR + uD + uU - 4.0 * uc) * inv_dx2;
            const double g_half = 0.5 * damping_[i] * dt;
            const double inv_denom = 1.0 / (1.0 + g_half);
            const double accel = speed2_[i] * lap;

            next_[i] = inv_denom * (2.0 * uc - (1.0 - g_half) * prev_[i] + dt2 * accel);
        }
    }

    // Zero Dirichlet outer boundary rim
    for (int k = 0; k < N; ++k) {
        next_[idx(k, 0)] = 0.0;
        next_[idx(k, N - 1)] = 0.0;
        next_[idx(0, k)] = 0.0;
        next_[idx(N - 1, k)] = 0.0;
    }

    // Triple-buffer pointer rotation
    double* tmp = prev_;
    prev_ = curr_;
    curr_ = next_;
    next_ = tmp;
}

double WaveHeightfield::total_energy() const {
    double e = 0.0;
    for (int y = 1; y < N - 1; ++y) {
        for (int x = 1; x < N - 1; ++x) {
            if (is_solid(x, y)) continue;
            const int i = idx(x, y);
            const double vel = curr_[i] - prev_[i];
            const double gx = curr_[idx(x + 1, y)] - curr_[idx(x - 1, y)];
            const double gy = curr_[idx(x, y + 1)] - curr_[idx(x, y - 1)];
            e += vel * vel + 0.25 * speed2_[i] * (gx * gx + gy * gy);
        }
    }
    return e;
}

double WaveHeightfield::caustic_flux_sum() const {
    // Optical caustic intensity proxy: Jacobian convergence of refracted rays
    // I ~ 1 / |det(I - alpha * H_u)| clamped to avoid singularity
    const double alpha = 0.35;
    double sum = 0.0;
    for (int y = 2; y < N - 2; ++y) {
        for (int x = 2; x < N - 2; ++x) {
            if (is_solid(x, y)) continue;
            const int i = idx(x, y);
            const double uc = curr_[i];
            const double uxx = curr_[idx(x + 1, y)] - 2.0 * uc + curr_[idx(x - 1, y)];
            const double uyy = curr_[idx(x, y + 1)] - 2.0 * uc + curr_[idx(x, y - 1)];
            const double uxy = 0.25 * (curr_[idx(x + 1, y + 1)] - curr_[idx(x - 1, y + 1)]
                                     - curr_[idx(x + 1, y - 1)] + curr_[idx(x - 1, y - 1)]);
            const double det = (1.0 - alpha * uxx) * (1.0 - alpha * uyy) - (alpha * alpha * uxy * uxy);
            const double abs_det = fabs(det);
            const double intensity = 1.0 / (abs_det > 0.15 ? abs_det : 0.15);
            sum += intensity;
        }
    }
    return sum;
}
