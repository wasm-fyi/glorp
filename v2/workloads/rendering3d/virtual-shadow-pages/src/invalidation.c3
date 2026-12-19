module invalidation;

import mem;
import vsm_types;
import page_pool;

// Project 3D caster AABB into light-space 2D shadow plane bounds using SIMD128 vector arithmetic.
fn void update_caster_bounds(vsm_types::VsmWorkspace* ws, float light_skew_x, float light_skew_z) {
    float[<4>] skew = { light_skew_x, light_skew_z, 0.0f, 0.0f };
    for (int i = 0; i < ws.num_casters; i++) {
        vsm_types::ShadowCaster* c = &ws.casters[i];
        if (c.active == 0) continue;

        c.prev_min_x = c.curr_min_x;
        c.prev_min_y = c.curr_min_y;
        c.prev_max_x = c.curr_max_x;
        c.prev_max_y = c.curr_max_y;

        if (c.is_dynamic != 0) {
            c.cx += c.vx;
            c.cy += c.vy;
            c.cz += c.vz;
            if (c.cx > 95.0f || c.cx < -95.0f) c.vx = -c.vx;
            if (c.cz > 95.0f || c.cz < -95.0f) c.vz = -c.vz;
            if (c.cy > 14.0f || c.cy < 0.5f) c.vy = -c.vy;
            c.moved = 1;
        } else {
            c.moved = 0;
        }

        // Light projection shifts (x, z) proportionally to caster height (cy +- hy)
        float[<4>] center_xz = { c.cx, c.cz, c.cx, c.cz };
        float[<4>] half_xz = { c.hx, c.hz, c.hx, c.hz };
        float h_lo = mem::fmax_f(0.0f, c.cy - c.hy);
        float h_hi = mem::fmax_f(0.0f, c.cy + c.hy);

        float[<4>] shift_lo = skew * h_lo;
        float[<4>] shift_hi = skew * h_hi;
        float[<4>] min_s = {
            mem::fmin_f(shift_lo[0], shift_hi[0]),
            mem::fmin_f(shift_lo[1], shift_hi[1]),
            0.0f, 0.0f
        };
        float[<4>] max_s = {
            mem::fmax_f(shift_lo[0], shift_hi[0]),
            mem::fmax_f(shift_lo[1], shift_hi[1]),
            0.0f, 0.0f
        };

        float[<4>] lo = center_xz - half_xz + min_s;
        float[<4>] hi = center_xz + half_xz + max_s;
        c.curr_min_x = lo[0];
        c.curr_min_y = lo[1];
        c.curr_max_x = hi[0];
        c.curr_max_y = hi[1];
    }
}

fn void invalidate_rect_in_level(
    vsm_types::VsmWorkspace* ws,
    int level,
    float min_x, float min_y, float max_x, float max_y,
    ushort dirty_flag
) {
    vsm_types::ClipmapLevel* cl = &ws.levels[level];
    int px0 = mem::floor_i(min_x / cl.page_world_size);
    int py0 = mem::floor_i(min_y / cl.page_world_size);
    int px1 = mem::floor_i(max_x / cl.page_world_size);
    int py1 = mem::floor_i(max_y / cl.page_world_size);

    int ox = cl.origin_px;
    int oy = cl.origin_py;

    if (px1 < ox || px0 >= ox + vsm_types::GRID_DIM ||
        py1 < oy || py0 >= oy + vsm_types::GRID_DIM) {
        return;
    }

    px0 = mem::clamp_i(px0, ox, ox + vsm_types::GRID_DIM - 1);
    px1 = mem::clamp_i(px1, ox, ox + vsm_types::GRID_DIM - 1);
    py0 = mem::clamp_i(py0, oy, oy + vsm_types::GRID_DIM - 1);
    py1 = mem::clamp_i(py1, oy, oy + vsm_types::GRID_DIM - 1);

    for (int py = py0; py <= py1; py++) {
        for (int px = px0; px <= px1; px++) {
            int vidx = vsm_types::virt_index(level, px, py);
            vsm_types::PageEntry* pe = &ws.page_dir[vidx];
            if ((pe.flags & vsm_types::FLAG_ALLOCATED) != 0) {
                if ((pe.flags & dirty_flag) == 0) {
                    pe.flags |= dirty_flag;
                    if ((dirty_flag & vsm_types::FLAG_DIRTY_DYNAMIC) != 0) {
                        pe.flags &= (ushort)~vsm_types::FLAG_RESIDENT_DYNAMIC;
                        ws.stats.dynamic_invalidations++;
                    }
                    if ((dirty_flag & vsm_types::FLAG_DIRTY_STATIC) != 0) {
                        pe.flags &= (ushort)~vsm_types::FLAG_RESIDENT_STATIC;
                        ws.stats.static_invalidations++;
                    }
                    ws.dirty_bits[vidx >> 6] |= (1UL << (vidx & 63));
                }
            }
        }
    }
}

// Selectively invalidate only virtual pages overlapped by moved dynamic casters (and periodic static edits).
fn void invalidate_dirty_casters(vsm_types::VsmWorkspace* ws, int force_static_idx) {
    for (int i = 0; i < ws.num_casters; i++) {
        vsm_types::ShadowCaster* c = &ws.casters[i];
        if (c.active == 0) continue;

        if (c.is_dynamic != 0 && c.moved != 0) {
            for (int l = 0; l < vsm_types::NUM_CLIPMAPS; l++) {
                invalidate_rect_in_level(
                    ws, l, c.prev_min_x, c.prev_min_y, c.prev_max_x, c.prev_max_y,
                    vsm_types::FLAG_DIRTY_DYNAMIC
                );
                invalidate_rect_in_level(
                    ws, l, c.curr_min_x, c.curr_min_y, c.curr_max_x, c.curr_max_y,
                    vsm_types::FLAG_DIRTY_DYNAMIC
                );
            }
        } else if (i == force_static_idx) {
            for (int l = 0; l < vsm_types::NUM_CLIPMAPS; l++) {
                invalidate_rect_in_level(
                    ws, l, c.curr_min_x, c.curr_min_y, c.curr_max_x, c.curr_max_y,
                    vsm_types::FLAG_DIRTY_STATIC
                );
            }
        }
    }
}

// Rasterize overlapping casters into an 8x8 physical depth tile for a virtual page.
fn void rasterize_page_tile(vsm_types::VsmWorkspace* ws, int level, int vidx, int pid) {
    vsm_types::ClipmapLevel* cl = &ws.levels[level];
    int local_idx = vidx - level * vsm_types::PAGES_PER_LEVEL;
    int tx = local_idx & vsm_types::GRID_MASK;
    int ty = local_idx >> 5;

    // Recover world page coordinates from toroidal slot
    int wx_page = cl.origin_px + ((tx - cl.origin_px) & vsm_types::GRID_MASK);
    int wy_page = cl.origin_py + ((ty - cl.origin_py) & vsm_types::GRID_MASK);
    float page_min_x = (float)wx_page * cl.page_world_size;
    float page_min_y = (float)wy_page * cl.page_world_size;
    float page_max_x = page_min_x + cl.page_world_size;
    float page_max_y = page_min_y + cl.page_world_size;
    float sub_step = cl.page_world_size / (float)vsm_types::TILE_RES;

    int depth_base = pid * vsm_types::TILE_TEXELS;
    for (int t = 0; t < vsm_types::TILE_TEXELS; t++) {
        ws.phys_depth[depth_base + t] = 1.0f;
    }

    for (int ci = 0; ci < ws.num_casters; ci++) {
        vsm_types::ShadowCaster* c = &ws.casters[ci];
        if (c.active == 0) continue;
        if (c.curr_max_x < page_min_x || c.curr_min_x > page_max_x ||
            c.curr_max_y < page_min_y || c.curr_min_y > page_max_y) {
            continue;
        }

        float caster_depth = mem::clamp_f(1.0f - (c.cy + c.hy) * 0.04f, 0.05f, 0.98f);
        for (int ry = 0; ry < vsm_types::TILE_RES; ry++) {
            float py = page_min_y + ((float)ry + 0.5f) * sub_step;
            if (py < c.curr_min_y || py > c.curr_max_y) continue;
            for (int rx = 0; rx < vsm_types::TILE_RES; rx++) {
                float px = page_min_x + ((float)rx + 0.5f) * sub_step;
                if (px >= c.curr_min_x && px <= c.curr_max_x) {
                    int idx = depth_base + ry * vsm_types::TILE_RES + rx;
                    if (caster_depth < ws.phys_depth[idx]) {
                        ws.phys_depth[idx] = caster_depth;
                    }
                }
            }
        }
    }

    uint h = 2166136261u;
    for (int t = 0; t < vsm_types::TILE_TEXELS; t++) {
        uint q = (uint)(ws.phys_depth[depth_base + t] * 65535.0f);
        h ^= q;
        h *= 16777619u;
    }
    ws.phys_meta[pid].content_hash = h;
}

// Allocate and render requested virtual pages up to per-frame render budget.
fn void allocate_and_render_pages(vsm_types::VsmWorkspace* ws) {
    int rendered = 0;

    // Scan requested pages word-by-word using bitmask, prioritizing finest clipmaps (level 0..3)
    for (int w = 0; w < 64; w++) {
        ulong req = ws.requested_bits[w];
        if (req == 0) continue;

        for (int bit = 0; bit < 64; bit++) {
            if ((req & (1UL << bit)) == 0) continue;
            int vidx = (w << 6) + bit;
            int level = vidx >> 10;
            vsm_types::PageEntry* pe = &ws.page_dir[vidx];

            bool needs_alloc = (pe.flags & vsm_types::FLAG_ALLOCATED) == 0;
            bool is_dirty = (pe.flags & (vsm_types::FLAG_DIRTY_STATIC | vsm_types::FLAG_DIRTY_DYNAMIC)) != 0;

            if (!needs_alloc && !is_dirty) {
                ws.stats.cache_hits++;
                pe.last_used_frame = ws.frame_idx;
                if (pe.phys_id >= 0) {
                    ws.phys_meta[pe.phys_id].last_used_frame = ws.frame_idx;
                }
                continue;
            }

            ws.stats.cache_misses++;
            if (rendered >= vsm_types::MAX_RENDER_BUDGET) continue;

            int pid = page_pool::pool_alloc_for_virt(ws, vidx);
            if (pid < 0) continue;

            rasterize_page_tile(ws, level, vidx, pid);
            pe.flags &= (ushort)~(vsm_types::FLAG_DIRTY_STATIC | vsm_types::FLAG_DIRTY_DYNAMIC);
            pe.flags |= vsm_types::FLAG_RESIDENT_STATIC | vsm_types::FLAG_RESIDENT_DYNAMIC;
            ws.stats.pages_rendered++;
            rendered++;
        }
    }
}
