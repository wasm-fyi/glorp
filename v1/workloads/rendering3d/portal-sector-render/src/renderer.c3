module renderer;

import math3d;
import sector;

const int FB_W = 128;
const int FB_H = 96;
const int FB_PIXELS = FB_W * FB_H;
const double NEAR_Z = 0.08;
const int MAX_STACK_DEPTH = 10;

struct ScissorRect {
    int x0;
    int y0;
    int x1;
    int y1;
}

struct RenderStats {
    uint sectors_visited;
    uint portals_traversed;
    uint portals_culled;
    uint wall_pixels;
    uint flat_pixels;
    uint[sector::MAX_SECTORS] sector_visit_counts;
}

struct Framebuffer {
    uint[FB_PIXELS] pixels; // 0xFFRRGGBB
    int[FB_W] y_top;
    int[FB_W] y_bot;
    bool[sector::MAX_SECTORS] in_stack;
    RenderStats stats;
}

fn void fb_clear(Framebuffer* fb, uint clear_col) {
    for (int i = 0; i < FB_PIXELS; i++) {
        fb.pixels[i] = clear_col;
    }
    for (int x = 0; x < FB_W; x++) {
        fb.y_top[x] = 0;
        fb.y_bot[x] = FB_H;
    }
    for (int s = 0; s < sector::MAX_SECTORS; s++) {
        fb.in_stack[s] = false;
        fb.stats.sector_visit_counts[s] = 0;
    }
    fb.stats.sectors_visited = 0;
    fb.stats.portals_traversed = 0;
    fb.stats.portals_culled = 0;
    fb.stats.wall_pixels = 0;
    fb.stats.flat_pixels = 0;
}

fn uint shade_color(uint rgb, double factor, double u, double v, bool checker) @inline {
    if (checker) {
        int iu = ((int)(u * 2.0) + 1024) & 1;
        int iv = ((int)(v * 2.0) + 1024) & 1;
        if ((iu ^ iv) == 0) factor *= 0.82;
    } else {
        int iu = ((int)(u * 4.0) + 1024) & 3;
        int iv = ((int)(v * 4.0) + 1024) & 3;
        if (iu == 0 || iv == 0) factor *= 0.84;
    }
    factor = math3d::clamp_f(factor, 0.08, 1.0);
    uint r = (uint)(((double)((rgb >> 16) & 0xFF)) * factor);
    uint g = (uint)(((double)((rgb >> 8) & 0xFF)) * factor);
    uint b = (uint)(((double)(rgb & 0xFF)) * factor);
    if (r > 255) r = 255;
    if (g > 255) g = 255;
    if (b > 255) b = 255;
    return 0xFF000000 | (r << 16) | (g << 8) | b;
}

// Clip segment in camera space against z >= NEAR_Z; also outputs parametric t0, t1 in [0, 1]
fn bool clip_near_segment(
    math3d::Vec2* a, math3d::Vec2* b,
    double* t0_out, double* t1_out
) {
    double z0 = a.z;
    double z1 = b.z;
    if (z0 < NEAR_Z && z1 < NEAR_Z) return false;

    double t0 = 0.0;
    double t1 = 1.0;
    double dx = b.x - a.x;
    double dz = z1 - z0;

    if (z0 < NEAR_Z) {
        t0 = (NEAR_Z - z0) / dz;
    } else if (z1 < NEAR_Z) {
        t1 = (NEAR_Z - z0) / dz;
    }

    math3d::Vec2 na = (math3d::Vec2) { .x = a.x + t0 * dx, .z = z0 + t0 * dz };
    math3d::Vec2 nb = (math3d::Vec2) { .x = a.x + t1 * dx, .z = z0 + t1 * dz };
    *a = na;
    *b = nb;
    *t0_out = t0;
    *t1_out = t1;
    return true;
}

fn double proj_x(math3d::Camera* cam, double cx, double cz) @inline {
    return ((double)FB_W * 0.5) + (cx / cz) * cam.focal_x;
}

fn double proj_y(math3d::Camera* cam, double wy, double cz) @inline {
    return ((double)FB_H * 0.5) - ((wy - cam.y) / cz) * cam.focal_y;
}

fn void render_sector(
    Framebuffer* fb,
    sector::Level* lvl,
    math3d::Camera* cam,
    int sector_id,
    ScissorRect scissor,
    int depth
) {
    if (depth >= MAX_STACK_DEPTH) return;
    if (sector_id < 0 || sector_id >= lvl.num_sectors) return;
    if (scissor.x0 >= scissor.x1 || scissor.y0 >= scissor.y1) return;
    if (fb.in_stack[sector_id]) return;

    fb.in_stack[sector_id] = true;
    fb.stats.sectors_visited++;
    fb.stats.sector_visit_counts[sector_id]++;

    sector::Sector* sec = &lvl.sectors[sector_id];
    double half_w = (double)FB_W * 0.5;
    double half_h = (double)FB_H * 0.5;

    for (int wi = 0; wi < sec.num_walls; wi++) {
        sector::Wall* w = &sec.walls[wi];
        math3d::Vec2 ca = math3d::world_to_cam(cam, w.x0, w.z0);
        math3d::Vec2 cb = math3d::world_to_cam(cam, w.x1, w.z1);

        double t0 = 0.0;
        double t1 = 1.0;
        if (!clip_near_segment(&ca, &cb, &t0, &t1)) {
            if (w.portal_target >= 0) fb.stats.portals_culled++;
            continue;
        }

        double sx0 = proj_x(cam, ca.x, ca.z);
        double sx1 = proj_x(cam, cb.x, cb.z);

        // Backface cull: in this projection sx0 must be < sx1 for front-facing CW/CCW wall
        // Wait: if a wall spans across left-to-right or right-to-left, enforce consistent orientation:
        // Determinant in camera space: ca.x * cb.z - ca.z * cb.x > 0 means ca is left of cb (sx0 < sx1).
        if (sx0 >= sx1 - 0.001) {
            if (w.portal_target >= 0) fb.stats.portals_culled++;
            continue;
        }

        int ix0 = (int)(sx0 + 0.999999);
        int ix1 = (int)(sx1 + 0.999999);
        int cx0 = math3d::max_i(ix0, scissor.x0);
        int cx1 = math3d::min_i(ix1, scissor.x1);
        if (cx0 >= cx1) {
            if (w.portal_target >= 0) fb.stats.portals_culled++;
            continue;
        }

        double y_ceil_0 = proj_y(cam, sec.ceil_y, ca.z);
        double y_ceil_1 = proj_y(cam, sec.ceil_y, cb.z);
        double y_floor_0 = proj_y(cam, sec.floor_y, ca.z);
        double y_floor_1 = proj_y(cam, sec.floor_y, cb.z);

        double inv_z0 = 1.0 / ca.z;
        double inv_z1 = 1.0 / cb.z;
        double wall_dx = w.x1 - w.x0;
        double wall_dz = w.z1 - w.z0;
        double wall_len = math3d::sqrt_approx(wall_dx * wall_dx + wall_dz * wall_dz);
        double u0_over_z = (t0 * wall_len) * inv_z0;
        double u1_over_z = (t1 * wall_len) * inv_z1;

        double span_x = sx1 - sx0;
        double inv_span_x = 1.0 / span_x;

        bool is_portal = w.portal_target >= 0 && !fb.in_stack[w.portal_target];
        double ny_ceil_0 = y_ceil_0;
        double ny_ceil_1 = y_ceil_1;
        double ny_floor_0 = y_floor_0;
        double ny_floor_1 = y_floor_1;
        if (is_portal) {
            sector::Sector* nsec = &lvl.sectors[w.portal_target];
            double p_ceil = math3d::min_f(sec.ceil_y, nsec.ceil_y);
            double p_floor = math3d::max_f(sec.floor_y, nsec.floor_y);
            ny_ceil_0 = proj_y(cam, p_ceil, ca.z);
            ny_ceil_1 = proj_y(cam, p_ceil, cb.z);
            ny_floor_0 = proj_y(cam, p_floor, ca.z);
            ny_floor_1 = proj_y(cam, p_floor, cb.z);
        }

        // Track tight portal scissor rect for recursive traversal
        int p_min_x = FB_W;
        int p_max_x = -1;
        int p_min_y = FB_H;
        int p_max_y = -1;

        // Save y_top / y_bot for columns covered by this portal
        int[FB_W] saved_top;
        int[FB_W] saved_bot;

        for (int x = cx0; x < cx1; x++) {
            int col_top = math3d::max_i(fb.y_top[x], scissor.y0);
            int col_bot = math3d::min_i(fb.y_bot[x], scissor.y1);
            if (col_top >= col_bot) continue;

            double frac = math3d::clamp_f(((double)x + 0.5 - sx0) * inv_span_x, 0.0, 1.0);
            double inv_z = inv_z0 + frac * (inv_z1 - inv_z0);
            double z_col = 1.0 / inv_z;
            double u_tex = (u0_over_z + frac * (u1_over_z - u0_over_z)) * z_col;
            double fog = sec.light_level / (1.0 + 0.045 * z_col);

            double yc = y_ceil_0 + frac * (y_ceil_1 - y_ceil_0);
            double yf = y_floor_0 + frac * (y_floor_1 - y_floor_0);

            int i_yc = math3d::clamp_i((int)(yc + 0.5), col_top, col_bot);
            int i_yf = math3d::clamp_i((int)(yf + 0.5), col_top, col_bot);

            // Ceiling span [col_top .. i_yc)
            for (int y = col_top; y < i_yc; y++) {
                double dy = half_h - ((double)y + 0.5);
                if (dy < 0.25) dy = 0.25;
                double row_z = ((sec.ceil_y - cam.y) * cam.focal_y) / dy;
                double row_x = ((((double)x + 0.5) - half_w) / cam.focal_x) * row_z;
                double wx = cam.x + row_x * cam.cos_y + row_z * cam.sin_y;
                double wz = cam.z - row_x * cam.sin_y + row_z * cam.cos_y;
                double cfog = sec.light_level / (1.0 + 0.04 * math3d::abs_f(row_z));
                fb.pixels[y * FB_W + x] = shade_color(sec.ceil_color, cfog, wx, wz, true);
                fb.stats.flat_pixels++;
            }

            // Floor span [i_yf .. col_bot)
            for (int y = i_yf; y < col_bot; y++) {
                double dy = ((double)y + 0.5) - half_h;
                if (dy < 0.25) dy = 0.25;
                double row_z = ((cam.y - sec.floor_y) * cam.focal_y) / dy;
                double row_x = ((((double)x + 0.5) - half_w) / cam.focal_x) * row_z;
                double wx = cam.x + row_x * cam.cos_y + row_z * cam.sin_y;
                double wz = cam.z - row_x * cam.sin_y + row_z * cam.cos_y;
                double ffog = sec.light_level / (1.0 + 0.04 * math3d::abs_f(row_z));
                fb.pixels[y * FB_W + x] = shade_color(sec.floor_color, ffog, wx, wz, true);
                fb.stats.flat_pixels++;
            }

            if (!is_portal) {
                // Solid wall span [i_yc .. i_yf)
                double span_y = yf - yc;
                double inv_sy = span_y > 1e-6 ? 1.0 / span_y : 0.0;
                for (int y = i_yc; y < i_yf; y++) {
                    double v = ((double)y + 0.5 - yc) * inv_sy;
                    fb.pixels[y * FB_W + x] = shade_color(w.base_color, fog, u_tex, v * 2.0, false);
                    fb.stats.wall_pixels++;
                }
            } else {
                // Portal: render upper trim [i_yc .. i_nyc) and lower trim [i_nyf .. i_yf)
                double nyc = ny_ceil_0 + frac * (ny_ceil_1 - ny_ceil_0);
                double nyf = ny_floor_0 + frac * (ny_floor_1 - ny_floor_0);
                int i_nyc = math3d::clamp_i((int)(nyc + 0.5), i_yc, i_yf);
                int i_nyf = math3d::clamp_i((int)(nyf + 0.5), i_yc, i_yf);
                if (i_nyc > i_nyf) {
                    int mid = (i_nyc + i_nyf) / 2;
                    i_nyc = mid;
                    i_nyf = mid;
                }

                double span_y = yf - yc;
                double inv_sy = span_y > 1e-6 ? 1.0 / span_y : 0.0;
                for (int y = i_yc; y < i_nyc; y++) {
                    double v = ((double)y + 0.5 - yc) * inv_sy;
                    fb.pixels[y * FB_W + x] = shade_color(w.trim_color, fog, u_tex, v * 2.0, false);
                    fb.stats.wall_pixels++;
                }
                for (int y = i_nyf; y < i_yf; y++) {
                    double v = ((double)y + 0.5 - yc) * inv_sy;
                    fb.pixels[y * FB_W + x] = shade_color(w.trim_color, fog, u_tex, v * 2.0, false);
                    fb.stats.wall_pixels++;
                }

                // Update portal scissor rect & save column window
                saved_top[x] = fb.y_top[x];
                saved_bot[x] = fb.y_bot[x];
                if (i_nyc < i_nyf) {
                    fb.y_top[x] = i_nyc;
                    fb.y_bot[x] = i_nyf;
                    if (x < p_min_x) p_min_x = x;
                    if (x + 1 > p_max_x) p_max_x = x + 1;
                    if (i_nyc < p_min_y) p_min_y = i_nyc;
                    if (i_nyf > p_max_y) p_max_y = i_nyf;
                } else {
                    fb.y_top[x] = 0;
                    fb.y_bot[x] = 0;
                }
            }
        }

        if (is_portal) {
            if (p_min_x < p_max_x && p_min_y < p_max_y) {
                fb.stats.portals_traversed++;
                ScissorRect next_scissor = (ScissorRect) {
                    .x0 = p_min_x,
                    .y0 = p_min_y,
                    .x1 = p_max_x,
                    .y1 = p_max_y,
                };
                render_sector(fb, lvl, cam, w.portal_target, next_scissor, depth + 1);
            } else {
                fb.stats.portals_culled++;
            }

            // Restore column window after returning from recursive portal traversal
            for (int x = cx0; x < cx1; x++) {
                if (fb.y_top[x] != 0 || fb.y_bot[x] != 0 || saved_bot[x] != 0) {
                    // Only restore columns that were touched by this portal
                    int col_top = math3d::max_i(saved_top[x], scissor.y0);
                    int col_bot = math3d::min_i(saved_bot[x], scissor.y1);
                    if (col_top < col_bot) {
                        fb.y_top[x] = saved_top[x];
                        fb.y_bot[x] = saved_bot[x];
                    }
                }
            }
        }
    }

    fb.in_stack[sector_id] = false;
}
