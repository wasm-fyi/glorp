module main;

import mem;
import vsm_types;
import page_pool;
import clipmap;
import invalidation;

vsm_types::VsmWorkspace g_ws;

fn ulong mix64(ulong h, ulong v) @inline {
    h ^= v;
    h *= 1099511628211;
    h ^= h >> 33;
    return h;
}

fn void populate_scene_casters(vsm_types::VsmWorkspace* ws) {
    uint rng = 0x9E3779B9u;
    ws.num_casters = 160;
    for (int i = 0; i < ws.num_casters; i++) {
        vsm_types::ShadowCaster* c = &ws.casters[i];
        c.active = 1;
        c.is_dynamic = (i < 40) ? 1 : 0;
        c.cx = (mem::rand_f01(&rng) * 2.0f - 1.0f) * 88.0f;
        c.cz = (mem::rand_f01(&rng) * 2.0f - 1.0f) * 88.0f;
        c.cy = 1.0f + mem::rand_f01(&rng) * 7.0f;
        c.hx = 0.6f + mem::rand_f01(&rng) * 2.4f;
        c.hy = 0.8f + mem::rand_f01(&rng) * 3.0f;
        c.hz = 0.6f + mem::rand_f01(&rng) * 2.4f;
        if (c.is_dynamic != 0) {
            c.vx = (mem::rand_f01(&rng) * 2.0f - 1.0f) * 0.85f;
            c.vy = (mem::rand_f01(&rng) * 2.0f - 1.0f) * 0.12f;
            c.vz = (mem::rand_f01(&rng) * 2.0f - 1.0f) * 0.85f;
        } else {
            c.vx = 0.0f;
            c.vy = 0.0f;
            c.vz = 0.0f;
        }
        c.curr_min_x = c.cx - c.hx;
        c.curr_min_y = c.cz - c.hz;
        c.curr_max_x = c.cx + c.hx;
        c.curr_max_y = c.cz + c.hz;
        c.prev_min_x = c.curr_min_x;
        c.prev_min_y = c.curr_min_y;
        c.prev_max_x = c.curr_max_x;
        c.prev_max_y = c.curr_max_y;
        c.moved = 0;
    }
}

fn ulong verify_vsm_invariants() {
    page_pool::pool_init(&g_ws);
    clipmap::clipmaps_init(&g_ws, 0.0f, 0.0f);

    // 1. Allocate 300 pages in level 0 and test toroidal scroll by (2, 1) pages
    for (int py = 0; py < vsm_types::GRID_DIM; py++) {
        for (int px = 0; px < vsm_types::GRID_DIM; px++) {
            if (((px + py) & 3) == 0) {
                int vidx = vsm_types::virt_index(0, px, py);
                int pid = page_pool::pool_alloc_for_virt(&g_ws, vidx);
                if (pid < 0) return 0xDEAD0001;
            }
        }
    }
    int used_before = page_pool::pool_count_used(&g_ws);
    if (used_before != 256 || used_before + g_ws.free_top != vsm_types::PHYS_POOL_SIZE) {
        return 0xDEAD0002;
    }

    // Scroll level 0 by exactly (2, 1) pages
    float page_sz0 = g_ws.levels[0].page_world_size;
    clipmap::clipmaps_scroll(&g_ws, 2.0f * page_sz0, 1.0f * page_sz0);

    int used_after = page_pool::pool_count_used(&g_ws);
    if (used_after + g_ws.free_top != vsm_types::PHYS_POOL_SIZE) {
        return 0xDEAD0003;
    }
    if (g_ws.stats.pages_scrolled_invalidated == 0 || used_after >= used_before) {
        return 0xDEAD0004;
    }

    // 2. Selective dynamic caster invalidation leaves static residency intact
    int test_vidx = vsm_types::virt_index(0, g_ws.levels[0].origin_px + 16, g_ws.levels[0].origin_py + 16);
    int test_pid = page_pool::pool_alloc_for_virt(&g_ws, test_vidx);
    if (test_pid < 0) return 0xDEAD0005;
    g_ws.page_dir[test_vidx].flags &= (ushort)~(vsm_types::FLAG_DIRTY_STATIC | vsm_types::FLAG_DIRTY_DYNAMIC);
    g_ws.page_dir[test_vidx].flags |= vsm_types::FLAG_RESIDENT_STATIC | vsm_types::FLAG_RESIDENT_DYNAMIC;

    g_ws.num_casters = 1;
    g_ws.casters[0].active = 1;
    g_ws.casters[0].is_dynamic = 1;
    g_ws.casters[0].moved = 1;
    float px_world = ((float)(g_ws.levels[0].origin_px + 16) + 0.5f) * page_sz0;
    float py_world = ((float)(g_ws.levels[0].origin_py + 16) + 0.5f) * page_sz0;
    g_ws.casters[0].prev_min_x = px_world - 0.1f;
    g_ws.casters[0].prev_min_y = py_world - 0.1f;
    g_ws.casters[0].prev_max_x = px_world + 0.1f;
    g_ws.casters[0].prev_max_y = py_world + 0.1f;
    g_ws.casters[0].curr_min_x = px_world - 0.1f;
    g_ws.casters[0].curr_min_y = py_world - 0.1f;
    g_ws.casters[0].curr_max_x = px_world + 0.1f;
    g_ws.casters[0].curr_max_y = py_world + 0.1f;

    invalidation::invalidate_dirty_casters(&g_ws, -1);
    ushort f = g_ws.page_dir[test_vidx].flags;
    if ((f & vsm_types::FLAG_DIRTY_DYNAMIC) == 0 ||
        (f & vsm_types::FLAG_RESIDENT_STATIC) == 0 ||
        (f & vsm_types::FLAG_DIRTY_STATIC) != 0) {
        return 0xDEAD0006;
    }

    return 0;
}

fn ulong benchmark() @export("benchmark") {
    ulong err = verify_vsm_invariants();
    if (err != 0) return err;

    page_pool::pool_init(&g_ws);
    populate_scene_casters(&g_ws);
    clipmap::clipmaps_init(&g_ws, 0.0f, 0.0f);

    ulong digest = 14695981039346656037UL;

    for (uint frame = 1; frame <= 48; frame++) {
        g_ws.frame_idx = frame;
        float t = (float)frame * 0.14f;
        float cam_x = mem::sin_approx(t * 0.7f) * 32.0f;
        float cam_z = mem::cos_approx(t * 0.5f) * 28.0f;
        float yaw = t * 0.35f;
        float sun_skew_x = 0.28f + 0.04f * mem::sin_approx(t * 0.2f);
        float sun_skew_z = 0.18f + 0.04f * mem::cos_approx(t * 0.2f);

        clipmap::clipmaps_scroll(&g_ws, cam_x, cam_z);
        clipmap::begin_frame_requests(&g_ws);
        clipmap::mark_gbuffer_requests(&g_ws, cam_x, cam_z, yaw);

        invalidation::update_caster_bounds(&g_ws, sun_skew_x, sun_skew_z);
        int static_edit_idx = ((frame & 7) == 0) ? (40 + ((int)frame % 120)) : -1;
        invalidation::invalidate_dirty_casters(&g_ws, static_edit_idx);
        invalidation::allocate_and_render_pages(&g_ws);

        int used = page_pool::pool_count_used(&g_ws);
        if (used + g_ws.free_top != vsm_types::PHYS_POOL_SIZE) {
            return 0xDEAD0007;
        }
        digest = mix64(digest, (ulong)used);
    }

    digest = mix64(digest, g_ws.stats.cache_hits);
    digest = mix64(digest, g_ws.stats.cache_misses);
    digest = mix64(digest, g_ws.stats.pages_allocated);
    digest = mix64(digest, g_ws.stats.pages_evicted);
    digest = mix64(digest, g_ws.stats.pages_scrolled_invalidated);
    digest = mix64(digest, g_ws.stats.dynamic_invalidations);
    digest = mix64(digest, g_ws.stats.static_invalidations);
    digest = mix64(digest, g_ws.stats.pages_rendered);

    for (int i = 0; i < vsm_types::TOTAL_VIRT_PAGES; i += 8) {
        digest = mix64(digest, (ulong)(uint)g_ws.page_dir[i].phys_id ^ ((ulong)g_ws.page_dir[i].flags << 16));
    }
    for (int p = 0; p < vsm_types::PHYS_POOL_SIZE; p++) {
        digest = mix64(digest, (ulong)g_ws.phys_meta[p].content_hash);
    }

    return digest;
}
