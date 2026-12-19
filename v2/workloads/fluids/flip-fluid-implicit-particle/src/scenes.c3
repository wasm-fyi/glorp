module scenes;

import types;
import math_simd;

fn void reset_tank_walls(types::FlipGrid* g) {
    g.solid_mask = {};
    for (uint i = 0; i < types::NX; i++) {
        g.solid_mask[types::idx_cell(i, 0)] = types::CELL_SOLID;
        g.solid_mask[types::idx_cell(i, types::NY - 1)] = types::CELL_SOLID;
    }
    for (uint j = 0; j < types::NY; j++) {
        g.solid_mask[types::idx_cell(0, j)] = types::CELL_SOLID;
        g.solid_mask[types::idx_cell(types::NX - 1, j)] = types::CELL_SOLID;
    }
}

fn void add_particle(types::ParticleSystem* ps, float x, float y, float vx, float vy) {
    if (ps.count >= types::MAX_PARTICLES) return;
    uint idx = ps.count;
    ps.px[idx] = x;
    ps.py[idx] = y;
    ps.vx[idx] = vx;
    ps.vy[idx] = vy;
    ps.count = idx + 1;
}

// Scene 1: Energetic Plunging Ocean Breaker rushing over a sloped submerged reef
fn void init_ocean_breaker(types::FlipGrid* g, types::ParticleSystem* ps) {
    reset_tank_walls(g);
    ps.count = 0;

    // Sloped submerged coral/sandbar reef on the right half (x in cells 34..62)
    for (uint i = 34; i < types::NX - 1; i++) {
        uint slope_h = 1 + (i - 34) / 3;
        if (slope_h > 11) slope_h = 11;
        for (uint j = 1; j <= slope_h; j++) {
            g.solid_mask[types::idx_cell(i, j)] = types::CELL_SOLID;
        }
    }

    uint rng = 0x51A54001;
    float h = types::CELL_SIZE;

    // Populate deep water basin + elevated plunging crest on the left with orbital surge velocity
    for (uint j = 1; j < 22; j++) {
        for (uint i = 1; i < types::NX - 1; i++) {
            if (g.solid_mask[types::idx_cell(i, j)] == types::CELL_SOLID) continue;

            // Wave surface profile: tall plunging bore on left (i < 24) sloping into calm basin
            uint surf_j = 11;
            if (i < 24) {
                uint peak = 21 - (i > 12 ? (i - 12) : (12 - i)) / 2;
                surf_j = peak;
            } else if (i < 34) {
                surf_j = 11 + (34 - i) / 3;
            }
            if (j > surf_j) continue;

            // 2x2 jittered sub-cell particles per fluid cell (~4 particles/cell)
            for (uint sj = 0; sj < 2; sj++) {
                for (uint si = 0; si < 2; si++) {
                    float rx = 0.25 + 0.5 * (float)si + (math_simd::rand_unit(&rng) - 0.5) * 0.24;
                    float ry = 0.25 + 0.5 * (float)sj + (math_simd::rand_unit(&rng) - 0.5) * 0.24;
                    float x = ((float)i + rx) * h;
                    float y = ((float)j + ry) * h;

                    // Orbital surge momentum: crest accelerates forward & curls over reef
                    float vx = 0.0;
                    float vy = 0.0;
                    if (i < 28) {
                        float depth_frac = (float)j / (float)surf_j;
                        vx = 2.6 + 2.4 * depth_frac;
                        vy = (i > 14 && j > 13) ? 1.1 : -0.15;
                    }
                    add_particle(ps, x, y, vx, vy);
                }
            }
        }
    }
}

// Scene 2: Twin Colliding Dam-Break Columns + Central Deflector + Overhead Pouring Jet
fn void init_pouring_dam_break(types::FlipGrid* g, types::ParticleSystem* ps) {
    reset_tank_walls(g);
    ps.count = 0;

    // Submerged central weir/baffle obstacle (i = 30..33, j = 1..7) to amplify splash plumes
    for (uint i = 30; i <= 33; i++) {
        for (uint j = 1; j <= 7; j++) {
            g.solid_mask[types::idx_cell(i, j)] = types::CELL_SOLID;
        }
    }

    uint rng = 0xD4B80002;
    float h = types::CELL_SIZE;

    // Left water column (i = 1..15, j = 1..22) and right water column (i = 48..62, j = 1..18)
    for (uint j = 1; j <= 22; j++) {
        for (uint i = 1; i < types::NX - 1; i++) {
            bool in_left = (i <= 15 && j <= 22);
            bool in_right = (i >= 48 && j <= 18);
            bool in_floor = (j <= 3 && g.solid_mask[types::idx_cell(i, j)] != types::CELL_SOLID);
            if (!in_left && !in_right && !in_floor) continue;

            for (uint sj = 0; sj < 2; sj++) {
                for (uint si = 0; si < 2; si++) {
                    float rx = 0.25 + 0.5 * (float)si + (math_simd::rand_unit(&rng) - 0.5) * 0.22;
                    float ry = 0.25 + 0.5 * (float)sj + (math_simd::rand_unit(&rng) - 0.5) * 0.22;
                    float x = ((float)i + rx) * h;
                    float y = ((float)j + ry) * h;
                    float vx = in_left ? 0.65 : (in_right ? -0.55 : 0.0);
                    add_particle(ps, x, y, vx, 0.0);
                }
            }
        }
    }
}

// Inject fresh pouring stream particles from an overhead angled nozzle during Scene 2
fn void inject_pouring_jet(types::ParticleSystem* ps, uint step, uint* rng) {
    float h = types::CELL_SIZE;
    float nozzle_x = 24.0 * h;
    float nozzle_y = 34.0 * h;
    for (uint k = 0; k < 14; k++) {
        float jx = (math_simd::rand_unit(rng) - 0.5) * 1.6 * h;
        float jy = (math_simd::rand_unit(rng) - 0.5) * 0.8 * h;
        float sweep = ((step & 15) < 8) ? 0.45 : -0.25;
        add_particle(ps, nozzle_x + jx, nozzle_y + jy, 1.35 + sweep, -3.2);
    }
}
