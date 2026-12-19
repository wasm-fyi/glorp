#include "satb_collector.hpp"

void SatinCollector::reset() {
    satb_rt_reset();
    free_top_ = 0;
    for (int32_t i = MAX_NODES - 1; i >= 1; i--) {
        free_stack_[free_top_++] = i;
        slot_used_[i] = 0;
    }
    slot_used_[0] = 0;
    for (int32_t i = 0; i < MAX_ROOTS; i++) {
        roots_[i] = 0;
    }
    marking_active_ = false;
    alloc_color_ = GC_WHITE;
    stat_allocs_ = 0;
    stat_reclaimed_ = 0;
    stat_slices_ = 0;
    stat_cycles_ = 0;
    stat_barrier_mix_ = 0;
}

int32_t SatinCollector::alloc_node(uint64_t payload) {
    if (free_top_ <= 0) {
        // Emergency synchronous finish + sweep if free list exhausted
        if (!marking_active_) begin_mark_cycle();
        finish_and_sweep();
        if (free_top_ <= 0) return 0;
    }
    int32_t id = free_stack_[--free_top_];
    slot_used_[id] = 1;
    // Yuasa SATB: objects allocated during active marking start BLACK
    int32_t color = marking_active_ ? GC_BLACK : GC_WHITE;
    satb_alloc_node(id, color, static_cast<int64_t>(payload));
    stat_allocs_++;
    return id;
}

void SatinCollector::set_root(int32_t slot, int32_t node_id) {
    if (slot < 0 || slot >= MAX_ROOTS) return;
    int32_t old_root = roots_[slot];
    if (marking_active_ && old_root > 0) {
        stat_barrier_mix_ ^= static_cast<uint64_t>(satb_barrier_push(old_root, node_id));
    }
    roots_[slot] = node_id;
    if (marking_active_ && node_id > 0) {
        satb_shade_root(node_id);
    }
}

int32_t SatinCollector::get_root(int32_t slot) const {
    if (slot < 0 || slot >= MAX_ROOTS) return 0;
    return roots_[slot];
}

void SatinCollector::write_field(int32_t obj_id, int32_t slot, int32_t new_target) {
    if (obj_id <= 0 || slot < 0 || slot >= 4) return;
    // Yuasa pre-write SATB barrier: capture overwritten reference before store!
    if (marking_active_) {
        int32_t old_target = satb_get_ref(obj_id, slot);
        if (old_target > 0) {
            stat_barrier_mix_ = (stat_barrier_mix_ * 1315423911ULL) ^
                static_cast<uint64_t>(satb_barrier_push(old_target, new_target));
        }
    }
    satb_set_ref(obj_id, slot, new_target);
}

int32_t SatinCollector::read_field(int32_t obj_id, int32_t slot) const {
    if (obj_id <= 0 || slot < 0 || slot >= 4) return 0;
    return satb_get_ref(obj_id, slot);
}

void SatinCollector::begin_mark_cycle() {
    if (marking_active_) return;
    marking_active_ = true;
    alloc_color_ = GC_BLACK;
    for (int32_t r = 0; r < MAX_ROOTS; r++) {
        if (roots_[r] > 0) {
            satb_shade_root(roots_[r]);
        }
    }
    stat_cycles_++;
}

void SatinCollector::incremental_mark_step(int32_t budget) {
    if (!marking_active_) return;
    satb_mark_slice(budget);
    stat_slices_++;
}

void SatinCollector::finish_and_sweep() {
    if (!marking_active_) return;
    // Drain any remaining gray work & SATB barrier buffer
    while (satb_mark_slice(64) > 0) {
        stat_slices_++;
    }
    satb_mark_slice(64);
    marking_active_ = false;
    alloc_color_ = GC_WHITE;

    // Sweep white unreachable WasmGC nodes and reset live black nodes to white
    for (int32_t id = 1; id < MAX_NODES; id++) {
        if (!slot_used_[id]) continue;
        int32_t c = satb_get_color(id);
        stat_barrier_mix_ ^= static_cast<uint64_t>(satb_call_sweep_hook(id, c));
        if (c == GC_WHITE) {
            satb_free_node(id);
            slot_used_[id] = 0;
            free_stack_[free_top_++] = id;
            stat_reclaimed_++;
        } else {
            satb_set_color(id, GC_WHITE);
        }
    }
}

uint64_t SatinCollector::verify_live_graph() const {
    uint8_t visited[MAX_NODES];
    for (int32_t i = 0; i < MAX_NODES; i++) visited[i] = 0;

    int32_t queue[MAX_NODES];
    int32_t qh = 0, qt = 0;
    for (int32_t r = 0; r < MAX_ROOTS; r++) {
        int32_t rid = roots_[r];
        if (rid > 0 && !visited[rid]) {
            visited[rid] = 1;
            queue[qt++] = rid;
        }
    }

    uint64_t h = 0x5341544247433031ULL;
    while (qh < qt) {
        int32_t id = queue[qh++];
        if (!satb_get_alive(id)) {
            return 0xDEADDEADDEADDEADULL;
        }
        h = (h * 16777619ULL) ^ static_cast<uint64_t>(satb_get_payload(id));
        for (int32_t s = 0; s < 4; s++) {
            int32_t ch = satb_get_ref(id, s);
            if (ch > 0 && !visited[ch]) {
                visited[ch] = 1;
                queue[qt++] = ch;
            }
        }
    }
    return h ^ static_cast<uint64_t>(qt);
}
