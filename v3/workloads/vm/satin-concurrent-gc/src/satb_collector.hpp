#pragma once

#include <stdint.h>

#define SATB_IMPORT __attribute__((import_module("satb_rt")))

extern "C" {
SATB_IMPORT void satb_rt_reset(void);
SATB_IMPORT void satb_alloc_node(int32_t id, int32_t init_color, int64_t payload);
SATB_IMPORT void satb_free_node(int32_t id);
SATB_IMPORT int32_t satb_get_color(int32_t id);
SATB_IMPORT void satb_set_color(int32_t id, int32_t color);
SATB_IMPORT int32_t satb_get_alive(int32_t id);
SATB_IMPORT int64_t satb_get_payload(int32_t id);
SATB_IMPORT int32_t satb_get_ref(int32_t id, int32_t slot);
SATB_IMPORT void satb_set_ref(int32_t id, int32_t slot, int32_t tgt);
SATB_IMPORT int32_t satb_barrier_push(int32_t old_id, int32_t new_id);
SATB_IMPORT void satb_shade_root(int32_t id);
SATB_IMPORT int32_t satb_mark_slice(int32_t budget);
SATB_IMPORT int32_t satb_call_sweep_hook(int32_t id, int32_t color);
SATB_IMPORT int32_t satb_stat_barriers(void);
SATB_IMPORT int32_t satb_stat_marked(void);
SATB_IMPORT int32_t satb_stat_gray_sp(void);
}

enum GcColor : int32_t {
    GC_WHITE = 0,
    GC_GRAY = 1,
    GC_BLACK = 2,
};

class SatinCollector {
public:
    static constexpr int32_t MAX_NODES = 1900;
    static constexpr int32_t MAX_ROOTS = 32;

    void reset();
    int32_t alloc_node(uint64_t payload);
    void set_root(int32_t slot, int32_t node_id);
    int32_t get_root(int32_t slot) const;
    void write_field(int32_t obj_id, int32_t slot, int32_t new_target);
    int32_t read_field(int32_t obj_id, int32_t slot) const;

    void begin_mark_cycle();
    void incremental_mark_step(int32_t budget);
    void finish_and_sweep();
    uint64_t verify_live_graph() const;

    uint64_t total_allocs() const { return stat_allocs_; }
    uint64_t total_reclaimed() const { return stat_reclaimed_; }
    uint64_t total_slices() const { return stat_slices_; }
    uint64_t total_cycles() const { return stat_cycles_; }
    uint64_t barrier_checksum() const { return stat_barrier_mix_; }
    bool is_marking() const { return marking_active_; }

private:
    int32_t free_stack_[MAX_NODES];
    int32_t free_top_ = 0;
    uint8_t slot_used_[MAX_NODES];
    int32_t roots_[MAX_ROOTS];
    bool marking_active_ = false;
    int32_t alloc_color_ = GC_WHITE;

    uint64_t stat_allocs_ = 0;
    uint64_t stat_reclaimed_ = 0;
    uint64_t stat_slices_ = 0;
    uint64_t stat_cycles_ = 0;
    uint64_t stat_barrier_mix_ = 0;
};
