module page_pool;

import mem;
import vsm_types;

fn void pool_init(vsm_types::VsmWorkspace* ws) {
    *ws = {};

    for (int i = 0; i < vsm_types::TOTAL_VIRT_PAGES; i++) {
        ws.page_dir[i].phys_id = -1;
        ws.page_dir[i].flags = vsm_types::FLAG_NONE;
        ws.page_dir[i].last_used_frame = 0;
    }

    for (int i = 0; i < vsm_types::PHYS_POOL_SIZE; i++) {
        ws.phys_meta[i].virt_index = -1;
        ws.phys_meta[i].in_use = 0;
        ws.phys_meta[i].last_used_frame = 0;
        ws.phys_meta[i].content_hash = 0;
        ws.free_stack[i] = (short)(vsm_types::PHYS_POOL_SIZE - 1 - i);
    }
    ws.free_top = vsm_types::PHYS_POOL_SIZE;
    ws.clock_hand = 0;
    ws.frame_idx = 1;
}

fn void pool_free_virt_page(vsm_types::VsmWorkspace* ws, int vidx) {
    vsm_types::PageEntry* pe = &ws.page_dir[vidx];
    if ((pe.flags & vsm_types::FLAG_ALLOCATED) != 0 && pe.phys_id >= 0) {
        int pid = (int)pe.phys_id;
        ws.phys_meta[pid].virt_index = -1;
        ws.phys_meta[pid].in_use = 0;
        ws.free_stack[ws.free_top] = (short)pid;
        ws.free_top++;
    }
    pe.phys_id = -1;
    pe.flags = vsm_types::FLAG_NONE;
    pe.last_used_frame = 0;
}

// Evict an unrequested (or oldest-used) physical page using 2-pass Clock-LRU replacement.
fn int pool_evict_page(vsm_types::VsmWorkspace* ws) {
    int best_pid = -1;
    uint oldest_frame = 0xFFFFFFFF;

    // Pass 1: look for a page not requested in the current frame
    for (int step = 0; step < vsm_types::PHYS_POOL_SIZE; step++) {
        int pid = (ws.clock_hand + step) % vsm_types::PHYS_POOL_SIZE;
        vsm_types::PhysPageMeta* pm = &ws.phys_meta[pid];
        if (pm.in_use == 0) continue;
        int vidx = (int)pm.virt_index;
        if (vidx >= 0) {
            ushort flags = ws.page_dir[vidx].flags;
            if ((flags & vsm_types::FLAG_REQUESTED) == 0) {
                if (pm.last_used_frame < oldest_frame) {
                    oldest_frame = pm.last_used_frame;
                    best_pid = pid;
                    if (oldest_frame + 4 < ws.frame_idx) {
                        ws.clock_hand = (pid + 1) % vsm_types::PHYS_POOL_SIZE;
                        break;
                    }
                }
            }
        }
    }

    // Pass 2: fallback to globally oldest page if all physical pages are requested
    if (best_pid < 0) {
        for (int pid = 0; pid < vsm_types::PHYS_POOL_SIZE; pid++) {
            vsm_types::PhysPageMeta* pm = &ws.phys_meta[pid];
            if (pm.in_use != 0 && pm.last_used_frame < oldest_frame) {
                oldest_frame = pm.last_used_frame;
                best_pid = pid;
            }
        }
    }

    if (best_pid < 0) return -1;

    int old_vidx = (int)ws.phys_meta[best_pid].virt_index;
    if (old_vidx >= 0) {
        ws.page_dir[old_vidx].phys_id = -1;
        ws.page_dir[old_vidx].flags &= (ushort)~(
            vsm_types::FLAG_ALLOCATED |
            vsm_types::FLAG_RESIDENT_STATIC |
            vsm_types::FLAG_RESIDENT_DYNAMIC
        );
    }
    ws.phys_meta[best_pid].virt_index = -1;
    ws.phys_meta[best_pid].in_use = 0;
    ws.stats.pages_evicted++;
    return best_pid;
}

fn int pool_alloc_for_virt(vsm_types::VsmWorkspace* ws, int vidx) {
    vsm_types::PageEntry* pe = &ws.page_dir[vidx];
    if ((pe.flags & vsm_types::FLAG_ALLOCATED) != 0 && pe.phys_id >= 0) {
        int pid = (int)pe.phys_id;
        pe.last_used_frame = ws.frame_idx;
        ws.phys_meta[pid].last_used_frame = ws.frame_idx;
        return pid;
    }

    int pid = -1;
    if (ws.free_top > 0) {
        ws.free_top--;
        pid = (int)ws.free_stack[ws.free_top];
    } else {
        pid = pool_evict_page(ws);
    }
    if (pid < 0) return -1;

    ws.phys_meta[pid].virt_index = (short)vidx;
    ws.phys_meta[pid].in_use = 1;
    ws.phys_meta[pid].last_used_frame = ws.frame_idx;

    pe.phys_id = (short)pid;
    pe.flags |= vsm_types::FLAG_ALLOCATED | vsm_types::FLAG_DIRTY_STATIC | vsm_types::FLAG_DIRTY_DYNAMIC;
    pe.flags &= (ushort)~(vsm_types::FLAG_RESIDENT_STATIC | vsm_types::FLAG_RESIDENT_DYNAMIC);
    pe.last_used_frame = ws.frame_idx;

    ws.stats.pages_allocated++;
    return pid;
}

fn int pool_count_used(vsm_types::VsmWorkspace* ws) {
    int used = 0;
    for (int i = 0; i < vsm_types::PHYS_POOL_SIZE; i++) {
        if (ws.phys_meta[i].in_use != 0) used++;
    }
    return used;
}
