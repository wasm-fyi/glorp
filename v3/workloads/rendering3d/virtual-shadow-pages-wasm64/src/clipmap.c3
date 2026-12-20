module clipmap;

import mem;
import vsm_types;
import page_pool;

fn void clipmaps_init(vsm_types::VsmWorkspace* ws, float cam_x, float cam_z) {
    float base_extent = 16.0f;
    for (int l = 0; l < vsm_types::NUM_CLIPMAPS; l++) {
        float extent = base_extent * (float)(1 << l); // 16, 32, 64, 128 half-extent
        float page_sz = (2.0f * extent) / (float)vsm_types::GRID_DIM;
        float tex_sz = page_sz / 128.0f;
        ws.levels[l].level = l;
        ws.levels[l].world_extent = extent;
        ws.levels[l].page_world_size = page_sz;
        ws.levels[l].texel_world_size = tex_sz;
        ws.levels[l].origin_px = mem::floor_i(cam_x / page_sz) - (vsm_types::GRID_DIM / 2);
        ws.levels[l].origin_py = mem::floor_i(cam_z / page_sz) - (vsm_types::GRID_DIM / 2);
    }
}

// Scroll clipmap virtual page tables toroidally as camera moves, invalidating only newly exposed border strips.
fn void clipmaps_scroll(vsm_types::VsmWorkspace* ws, float cam_x, float cam_z) {
    for (int l = 0; l < vsm_types::NUM_CLIPMAPS; l++) {
        vsm_types::ClipmapLevel* cl = &ws.levels[l];
        int new_ox = mem::floor_i(cam_x / cl.page_world_size) - (vsm_types::GRID_DIM / 2);
        int new_oy = mem::floor_i(cam_z / cl.page_world_size) - (vsm_types::GRID_DIM / 2);
        int dx = new_ox - cl.origin_px;
        int dy = new_oy - cl.origin_py;

        if (dx == 0 && dy == 0) continue;

        int adx = dx < 0 ? -dx : dx;
        int ady = dy < 0 ? -dy : dy;

        if (adx >= vsm_types::GRID_DIM || ady >= vsm_types::GRID_DIM) {
            // Full level invalidation
            for (int py = 0; py < vsm_types::GRID_DIM; py++) {
                for (int px = 0; px < vsm_types::GRID_DIM; px++) {
                    int vidx = l * vsm_types::PAGES_PER_LEVEL + py * vsm_types::GRID_DIM + px;
                    if ((ws.page_dir[vidx].flags & vsm_types::FLAG_ALLOCATED) != 0) {
                        ws.stats.pages_scrolled_invalidated++;
                    }
                    page_pool::pool_free_virt_page(ws, vidx);
                }
            }
        } else {
            // Invalidate newly exposed X border columns
            if (dx > 0) {
                for (int step = 0; step < dx; step++) {
                    int world_px = cl.origin_px + vsm_types::GRID_DIM + step;
                    int tx = world_px & vsm_types::GRID_MASK;
                    for (int ty = 0; ty < vsm_types::GRID_DIM; ty++) {
                        int vidx = l * vsm_types::PAGES_PER_LEVEL + ty * vsm_types::GRID_DIM + tx;
                        if ((ws.page_dir[vidx].flags & vsm_types::FLAG_ALLOCATED) != 0) {
                            ws.stats.pages_scrolled_invalidated++;
                        }
                        page_pool::pool_free_virt_page(ws, vidx);
                    }
                }
            } else if (dx < 0) {
                for (int step = 1; step <= -dx; step++) {
                    int world_px = cl.origin_px - step;
                    int tx = world_px & vsm_types::GRID_MASK;
                    for (int ty = 0; ty < vsm_types::GRID_DIM; ty++) {
                        int vidx = l * vsm_types::PAGES_PER_LEVEL + ty * vsm_types::GRID_DIM + tx;
                        if ((ws.page_dir[vidx].flags & vsm_types::FLAG_ALLOCATED) != 0) {
                            ws.stats.pages_scrolled_invalidated++;
                        }
                        page_pool::pool_free_virt_page(ws, vidx);
                    }
                }
            }

            // Invalidate newly exposed Y border rows (avoid double-counting corners)
            if (dy > 0) {
                for (int step = 0; step < dy; step++) {
                    int world_py = cl.origin_py + vsm_types::GRID_DIM + step;
                    int ty = world_py & vsm_types::GRID_MASK;
                    for (int world_px = new_ox; world_px < new_ox + vsm_types::GRID_DIM; world_px++) {
                        // Skip columns already invalidated by X scroll
                        if (dx > 0 && world_px >= cl.origin_px + vsm_types::GRID_DIM) continue;
                        if (dx < 0 && world_px < cl.origin_px) continue;
                        int tx = world_px & vsm_types::GRID_MASK;
                        int vidx = l * vsm_types::PAGES_PER_LEVEL + ty * vsm_types::GRID_DIM + tx;
                        if ((ws.page_dir[vidx].flags & vsm_types::FLAG_ALLOCATED) != 0) {
                            ws.stats.pages_scrolled_invalidated++;
                        }
                        page_pool::pool_free_virt_page(ws, vidx);
                    }
                }
            } else if (dy < 0) {
                for (int step = 1; step <= -dy; step++) {
                    int world_py = cl.origin_py - step;
                    int ty = world_py & vsm_types::GRID_MASK;
                    for (int world_px = new_ox; world_px < new_ox + vsm_types::GRID_DIM; world_px++) {
                        if (dx > 0 && world_px >= cl.origin_px + vsm_types::GRID_DIM) continue;
                        if (dx < 0 && world_px < cl.origin_px) continue;
                        int tx = world_px & vsm_types::GRID_MASK;
                        int vidx = l * vsm_types::PAGES_PER_LEVEL + ty * vsm_types::GRID_DIM + tx;
                        if ((ws.page_dir[vidx].flags & vsm_types::FLAG_ALLOCATED) != 0) {
                            ws.stats.pages_scrolled_invalidated++;
                        }
                        page_pool::pool_free_virt_page(ws, vidx);
                    }
                }
            }
        }

        cl.origin_px = new_ox;
        cl.origin_py = new_oy;
    }
}

fn void begin_frame_requests(vsm_types::VsmWorkspace* ws) {
    mem::memset(&ws.requested_bits[0], 0, 64 * 8);
    mem::memset(&ws.dirty_bits[0], 0, 64 * 8);
    for (int i = 0; i < vsm_types::TOTAL_VIRT_PAGES; i++) {
        ws.page_dir[i].flags &= (ushort)~vsm_types::FLAG_REQUESTED;
    }
}

// Mark visible G-buffer surface samples into clipmap virtual page request masks.
fn void mark_gbuffer_requests(vsm_types::VsmWorkspace* ws, float cam_x, float cam_z, float yaw) {
    float cy = mem::cos_approx(yaw);
    float sy = mem::sin_approx(yaw);

    // 48 x 24 synthetic G-buffer depth tiles across the camera frustum
    for (int iy = 0; iy < 24; iy++) {
        float depth = 2.0f + (float)iy * 4.2f;
        // Select clipmap level based on view depth
        int level = 0;
        if (depth > 64.0f) { level = 3; }
        else if (depth > 32.0f) { level = 2; }
        else if (depth > 14.0f) { level = 1; }

        vsm_types::ClipmapLevel* cl = &ws.levels[level];
        float half_fov_w = depth * 0.65f;

        for (int ix = 0; ix < 48; ix++) {
            float u = ((float)ix / 47.0f) * 2.0f - 1.0f;
            float local_x = u * half_fov_w;
            float local_z = depth;

            float wx = cam_x + local_x * cy - local_z * sy;
            float wz = cam_z + local_x * sy + local_z * cy;

            int px = mem::floor_i(wx / cl.page_world_size);
            int py = mem::floor_i(wz / cl.page_world_size);

            if (px >= cl.origin_px && px < cl.origin_px + vsm_types::GRID_DIM &&
                py >= cl.origin_py && py < cl.origin_py + vsm_types::GRID_DIM) {
                int vidx = vsm_types::virt_index(level, px, py);
                ws.page_dir[vidx].flags |= vsm_types::FLAG_REQUESTED;
                ws.requested_bits[vidx >> 6] |= (1UL << (vidx & 63));
            }
        }
    }
}
