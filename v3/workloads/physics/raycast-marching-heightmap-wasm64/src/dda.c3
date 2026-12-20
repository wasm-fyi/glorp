module dda;

import mem;
import heightmap;

struct RayHit {
    bool hit;
    float t_hit;
    int cell_x;
    int cell_y;
    int cell_z;
    int normal_axis; // 0=X, 1=Y(top), 2=Z
    uint steps;
}

fn RayHit dda_heightmap_flat(
    TerrainWorld* w,
    float ox, float oy, float oz,
    float dx, float dy, float dz,
    float max_t
) {
    RayHit res;
    res.hit = false;
    res.t_hit = max_t;
    res.cell_x = -1;
    res.cell_y = 0;
    res.cell_z = -1;
    res.normal_axis = -1;
    res.steps = 0;

    // Clip ray to [0, GRID_N] x [0, GRID_N] XZ bounds
    float t0 = 0.0f;
    float t1 = max_t;
    float inv_dx = mem::m_fabsf(dx) > 1e-8f ? (1.0f / dx) : 1e12f;
    float inv_dz = mem::m_fabsf(dz) > 1e-8f ? (1.0f / dz) : 1e12f;

    float tx1 = (0.0f - ox) * inv_dx;
    float tx2 = ((float)heightmap::GRID_N - ox) * inv_dx;
    float txmin = mem::m_minf(tx1, tx2);
    float txmax = mem::m_maxf(tx1, tx2);
    if (txmin > t0) t0 = txmin;
    if (txmax < t1) t1 = txmax;

    float tz1 = (0.0f - oz) * inv_dz;
    float tz2 = ((float)heightmap::GRID_N - oz) * inv_dz;
    float tzmin = mem::m_minf(tz1, tz2);
    float tzmax = mem::m_maxf(tz1, tz2);
    if (tzmin > t0) t0 = tzmin;
    if (tzmax < t1) t1 = tzmax;

    if (t1 <= t0) return res;

    // Advance slightly inside grid if starting outside
    float t_cur = t0;
    float px = ox + (t_cur + 1e-4f) * dx;
    float pz = oz + (t_cur + 1e-4f) * dz;
    int cx = (int)mem::m_floorf(px);
    int cz = (int)mem::m_floorf(pz);
    if (cx < 0) cx = 0;
    if (cx >= heightmap::GRID_N) cx = heightmap::GRID_N - 1;
    if (cz < 0) cz = 0;
    if (cz >= heightmap::GRID_N) cz = heightmap::GRID_N - 1;

    int step_x = dx >= 0.0f ? 1 : -1;
    int step_z = dz >= 0.0f ? 1 : -1;

    float next_bx = (float)(cx + (step_x > 0 ? 1 : 0));
    float next_bz = (float)(cz + (step_z > 0 ? 1 : 0));
    float t_max_x = mem::m_fabsf(dx) > 1e-8f ? ((next_bx - ox) * inv_dx) : 1e20f;
    float t_max_z = mem::m_fabsf(dz) > 1e-8f ? ((next_bz - oz) * inv_dz) : 1e20f;
    float t_delta_x = mem::m_fabsf(dx) > 1e-8f ? mem::m_fabsf(inv_dx) : 1e20f;
    float t_delta_z = mem::m_fabsf(dz) > 1e-8f ? mem::m_fabsf(inv_dz) : 1e20f;

    int enter_axis = (txmin > tzmin) ? 0 : 2;
    if (t0 == 0.0f) enter_axis = 1;

    while (t_cur <= t1 && cx >= 0 && cx < heightmap::GRID_N && cz >= 0 && cz < heightmap::GRID_N) {
        res.steps++;
        float t_next = mem::m_minf(mem::m_minf(t_max_x, t_max_z), t1);
        float h = w.h0[cz * heightmap::GRID_N + cx];
        float y_in = oy + t_cur * dy;
        float y_out = oy + t_next * dy;

        if (y_in <= h) {
            res.hit = true;
            res.t_hit = t_cur;
            res.cell_x = cx;
            res.cell_z = cz;
            res.normal_axis = enter_axis;
            return res;
        }
        if (y_out <= h && dy < -1e-7f) {
            float t_top = (h - oy) / dy;
            if (t_top >= t_cur - 1e-5f && t_top <= t_next + 1e-5f) {
                res.hit = true;
                res.t_hit = mem::m_maxf(t_cur, t_top);
                res.cell_x = cx;
                res.cell_z = cz;
                res.normal_axis = 1;
                return res;
            }
        }

        if (t_max_x < t_max_z) {
            t_cur = t_max_x;
            t_max_x += t_delta_x;
            cx += step_x;
            enter_axis = 0;
        } else {
            t_cur = t_max_z;
            t_max_z += t_delta_z;
            cz += step_z;
            enter_axis = 2;
        }
    }
    return res;
}

fn RayHit mipmap_traverse_cell(
    TerrainWorld* w,
    int level, int cx, int cz,
    float ox, float oy, float oz,
    float dx, float dy, float dz,
    float t_cur, float t_end, int enter_axis,
    uint* steps_acc
) {
    (*steps_acc)++;
    RayHit miss;
    miss.hit = false;
    miss.t_hit = t_end;
    miss.cell_x = -1;
    miss.cell_y = 0;
    miss.cell_z = -1;
    miss.normal_axis = -1;
    miss.steps = *steps_acc;

    float cell_max = heightmap::get_mip(w, level, cx, cz);
    float y_in = oy + t_cur * dy;
    float y_out = oy + t_end * dy;
    if (mem::m_minf(y_in, y_out) > cell_max) {
        return miss;
    }

    if (level == 0) {
        if (y_in <= cell_max) {
            miss.hit = true;
            miss.t_hit = t_cur;
            miss.cell_x = cx;
            miss.cell_z = cz;
            miss.normal_axis = enter_axis;
            miss.steps = *steps_acc;
            return miss;
        }
        if (y_out <= cell_max && dy < -1e-7f) {
            float t_top = (cell_max - oy) / dy;
            if (t_top >= t_cur - 1e-5f && t_top <= t_end + 1e-5f) {
                miss.hit = true;
                miss.t_hit = mem::m_maxf(t_cur, t_top);
                miss.cell_x = cx;
                miss.cell_z = cz;
                miss.normal_axis = 1;
                miss.steps = *steps_acc;
                return miss;
            }
        }
        return miss;
    }

    // Subdivide into 2x2 child cells and step front-to-back with Amanatides-Woo
    int child_lvl = level - 1;
    float csize = (float)(1 << child_lvl);
    float mid_x = (float)(cx * 2 + 1) * csize;
    float mid_z = (float)(cz * 2 + 1) * csize;

    float px = ox + (t_cur + 1e-5f * (t_end - t_cur)) * dx;
    float pz = oz + (t_cur + 1e-5f * (t_end - t_cur)) * dz;
    int ix = (px >= mid_x) ? 1 : 0;
    int iz = (pz >= mid_z) ? 1 : 0;
    int step_x = dx >= 0.0f ? 1 : -1;
    int step_z = dz >= 0.0f ? 1 : -1;

    float t_split_x = mem::m_fabsf(dx) > 1e-8f ? ((mid_x - ox) / dx) : 1e20f;
    float t_split_z = mem::m_fabsf(dz) > 1e-8f ? ((mid_z - oz) / dz) : 1e20f;
    if (t_split_x < t_cur) t_split_x = 1e20f;
    if (t_split_z < t_cur) t_split_z = 1e20f;

    float cur_t = t_cur;
    int cur_axis = enter_axis;
    for (int iter = 0; iter < 3; iter++) {
        if (ix < 0 || ix > 1 || iz < 0 || iz > 1 || cur_t >= t_end) break;

        float next_t = t_end;
        int next_step_axis = -1;
        if (t_split_x < next_t) {
            next_t = t_split_x;
            next_step_axis = 0;
        }
        if (t_split_z < next_t) {
            next_t = t_split_z;
            next_step_axis = 2;
        }

        RayHit sub = mipmap_traverse_cell(
            w, child_lvl, cx * 2 + ix, cz * 2 + iz,
            ox, oy, oz, dx, dy, dz,
            cur_t, next_t, cur_axis, steps_acc
        );
        if (sub.hit) return sub;

        cur_t = next_t;
        if (next_step_axis == 0) {
            ix += step_x;
            t_split_x = 1e20f;
            cur_axis = 0;
        } else if (next_step_axis == 2) {
            iz += step_z;
            t_split_z = 1e20f;
            cur_axis = 2;
        } else {
            break;
        }
    }

    miss.steps = *steps_acc;
    return miss;
}

fn RayHit dda_heightmap_mipmap(
    TerrainWorld* w,
    float ox, float oy, float oz,
    float dx, float dy, float dz,
    float max_t
) {
    RayHit miss;
    miss.hit = false;
    miss.t_hit = max_t;
    miss.cell_x = -1;
    miss.cell_y = 0;
    miss.cell_z = -1;
    miss.normal_axis = -1;
    miss.steps = 0;

    float t0 = 0.0f;
    float t1 = max_t;
    float inv_dx = mem::m_fabsf(dx) > 1e-8f ? (1.0f / dx) : 1e12f;
    float inv_dz = mem::m_fabsf(dz) > 1e-8f ? (1.0f / dz) : 1e12f;

    float tx1 = (0.0f - ox) * inv_dx;
    float tx2 = ((float)heightmap::GRID_N - ox) * inv_dx;
    float txmin = mem::m_minf(tx1, tx2);
    float txmax = mem::m_maxf(tx1, tx2);
    if (txmin > t0) t0 = txmin;
    if (txmax < t1) t1 = txmax;

    float tz1 = (0.0f - oz) * inv_dz;
    float tz2 = ((float)heightmap::GRID_N - oz) * inv_dz;
    float tzmin = mem::m_minf(tz1, tz2);
    float tzmax = mem::m_maxf(tz1, tz2);
    if (tzmin > t0) t0 = tzmin;
    if (tzmax < t1) t1 = tzmax;

    if (t1 <= t0) return miss;
    int enter_axis = (txmin > tzmin) ? 0 : 2;
    if (t0 == 0.0f) enter_axis = 1;

    uint steps = 0;
    return mipmap_traverse_cell(
        w, heightmap::MIP_LEVELS - 1, 0, 0,
        ox, oy, oz, dx, dy, dz,
        t0, t1, enter_axis, &steps
    );
}

fn RayHit dda_voxel_3d(
    TerrainWorld* w,
    float ox, float oy, float oz,
    float dx, float dy, float dz,
    float max_t
) {
    RayHit res;
    res.hit = false;
    res.t_hit = max_t;
    res.cell_x = -1;
    res.cell_y = -1;
    res.cell_z = -1;
    res.normal_axis = -1;
    res.steps = 0;

    float t0 = 0.0f;
    float t1 = max_t;
    float inv_dx = mem::m_fabsf(dx) > 1e-8f ? (1.0f / dx) : 1e12f;
    float inv_dy = mem::m_fabsf(dy) > 1e-8f ? (1.0f / dy) : 1e12f;
    float inv_dz = mem::m_fabsf(dz) > 1e-8f ? (1.0f / dz) : 1e12f;

    float tx1 = (0.0f - ox) * inv_dx;
    float tx2 = ((float)heightmap::VOX_W - ox) * inv_dx;
    t0 = mem::m_maxf(t0, mem::m_minf(tx1, tx2));
    t1 = mem::m_minf(t1, mem::m_maxf(tx1, tx2));

    float ty1 = (0.0f - oy) * inv_dy;
    float ty2 = ((float)heightmap::VOX_H - oy) * inv_dy;
    t0 = mem::m_maxf(t0, mem::m_minf(ty1, ty2));
    t1 = mem::m_minf(t1, mem::m_maxf(ty1, ty2));

    float tz1 = (0.0f - oz) * inv_dz;
    float tz2 = ((float)heightmap::VOX_D - oz) * inv_dz;
    t0 = mem::m_maxf(t0, mem::m_minf(tz1, tz2));
    t1 = mem::m_minf(t1, mem::m_maxf(tz1, tz2));

    if (t1 <= t0) return res;

    float eps = t0 + 1e-4f;
    int cx = (int)mem::m_floorf(ox + eps * dx);
    int cy = (int)mem::m_floorf(oy + eps * dy);
    int cz = (int)mem::m_floorf(oz + eps * dz);
    if (cx < 0) { cx = 0; } else if (cx >= heightmap::VOX_W) { cx = heightmap::VOX_W - 1; }
    if (cy < 0) { cy = 0; } else if (cy >= heightmap::VOX_H) { cy = heightmap::VOX_H - 1; }
    if (cz < 0) { cz = 0; } else if (cz >= heightmap::VOX_D) { cz = heightmap::VOX_D - 1; }

    int step_x = dx >= 0.0f ? 1 : -1;
    int step_y = dy >= 0.0f ? 1 : -1;
    int step_z = dz >= 0.0f ? 1 : -1;

    float t_max_x = mem::m_fabsf(dx) > 1e-8f ? (((float)(cx + (step_x > 0 ? 1 : 0)) - ox) * inv_dx) : 1e20f;
    float t_max_y = mem::m_fabsf(dy) > 1e-8f ? (((float)(cy + (step_y > 0 ? 1 : 0)) - oy) * inv_dy) : 1e20f;
    float t_max_z = mem::m_fabsf(dz) > 1e-8f ? (((float)(cz + (step_z > 0 ? 1 : 0)) - oz) * inv_dz) : 1e20f;
    float t_dx = mem::m_fabsf(dx) > 1e-8f ? mem::m_fabsf(inv_dx) : 1e20f;
    float t_dy = mem::m_fabsf(dy) > 1e-8f ? mem::m_fabsf(inv_dy) : 1e20f;
    float t_dz = mem::m_fabsf(dz) > 1e-8f ? mem::m_fabsf(inv_dz) : 1e20f;

    float t_cur = t0;
    int axis = 1;
    while (t_cur <= t1 && cx >= 0 && cx < heightmap::VOX_W && cy >= 0 && cy < heightmap::VOX_H && cz >= 0 && cz < heightmap::VOX_D) {
        res.steps++;
        if (w.voxels[(cy * heightmap::VOX_D + cz) * heightmap::VOX_W + cx] != 0) {
            res.hit = true;
            res.t_hit = t_cur;
            res.cell_x = cx;
            res.cell_y = cy;
            res.cell_z = cz;
            res.normal_axis = axis;
            return res;
        }
        if (t_max_x < t_max_y) {
            if (t_max_x < t_max_z) {
                t_cur = t_max_x; t_max_x += t_dx; cx += step_x; axis = 0;
            } else {
                t_cur = t_max_z; t_max_z += t_dz; cz += step_z; axis = 2;
            }
        } else {
            if (t_max_y < t_max_z) {
                t_cur = t_max_y; t_max_y += t_dy; cy += step_y; axis = 1;
            } else {
                t_cur = t_max_z; t_max_z += t_dz; cz += step_z; axis = 2;
            }
        }
    }
    return res;
}
