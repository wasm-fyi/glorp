module region_rt;

nothrow @nogc extern(C):

enum ulong SLAB_BYTES = 4096;
enum uint MAX_SLABS = 512;      // 2 MiB of memory64 page slabs
enum uint MAX_REGIONS = 64;

struct SlabHeader {
    uint next_slab; // index in g_slabs, uint.max = null
    uint used;
}

struct RegionFrame {
    uint id;
    uint depth;
    uint head_slab;
    uint tail_slab;
    uint slab_count;
    ulong bytes_allocated;
    uint active;
}

__gshared align(16) ubyte[SLAB_BYTES * MAX_SLABS] g_mem64_arena;
__gshared SlabHeader[MAX_SLABS] g_slabs;
__gshared RegionFrame[MAX_REGIONS] g_regions;

__gshared uint g_free_slab_head = 0;
__gshared uint g_free_slab_count = 0;
__gshared uint g_region_sp = 0;
__gshared uint g_next_region_id = 1;

// Telemetry counters
__gshared ulong g_stat_regions_pushed = 0;
__gshared ulong g_stat_regions_dropped = 0;
__gshared ulong g_stat_slabs_reclaimed = 0;
__gshared ulong g_stat_allocs = 0;
__gshared ulong g_stat_bytes = 0;
__gshared ulong g_stat_escape_checks = 0;

void rt_reset() {
    for (uint i = 0; i < MAX_SLABS; i++) {
        g_slabs[i].next_slab = (i + 1 < MAX_SLABS) ? (i + 1) : uint.max;
        g_slabs[i].used = 0;
    }
    g_free_slab_head = 0;
    g_free_slab_count = MAX_SLABS;
    g_region_sp = 0;
    g_next_region_id = 1;

    g_stat_regions_pushed = 0;
    g_stat_regions_dropped = 0;
    g_stat_slabs_reclaimed = 0;
    g_stat_allocs = 0;
    g_stat_bytes = 0;
    g_stat_escape_checks = 0;
}

private uint pop_free_slab() {
    if (g_free_slab_head == uint.max) return uint.max;
    uint idx = g_free_slab_head;
    g_free_slab_head = g_slabs[idx].next_slab;
    g_slabs[idx].next_slab = uint.max;
    g_slabs[idx].used = 0;
    g_free_slab_count--;
    return idx;
}

uint rt_letregion_enter() {
    if (g_region_sp >= MAX_REGIONS) return uint.max;
    uint slab = pop_free_slab();
    if (slab == uint.max) return uint.max;
    uint slot = g_region_sp++;
    g_regions[slot].id = g_next_region_id++;
    g_regions[slot].depth = slot + 1;
    g_regions[slot].head_slab = slab;
    g_regions[slot].tail_slab = slab;
    g_regions[slot].slab_count = 1;
    g_regions[slot].bytes_allocated = 0;
    g_regions[slot].active = 1;
    g_stat_regions_pushed++;
    return slot;
}

// O(1) Tofte-Talpin lexical region drop: splices entire slab chain back to free-list
void rt_letregion_exit(uint slot) {
    if (slot >= g_region_sp || g_regions[slot].active == 0) return;
    uint head = g_regions[slot].head_slab;
    uint tail = g_regions[slot].tail_slab;
    if (head != uint.max && tail != uint.max) {
        g_slabs[tail].next_slab = g_free_slab_head;
        g_free_slab_head = head;
        g_free_slab_count += g_regions[slot].slab_count;
        g_stat_slabs_reclaimed += g_regions[slot].slab_count;
    }
    g_regions[slot].active = 0;
    g_regions[slot].head_slab = uint.max;
    g_regions[slot].tail_slab = uint.max;
    if (slot + 1 == g_region_sp) {
        g_region_sp--;
    }
    g_stat_regions_dropped++;
}

// 64-bit pointer allocation inside region `slot`
void* rt_ralloc(uint slot, ulong size) {
    if (slot >= MAX_REGIONS || g_regions[slot].active == 0) return null;
    ulong aligned = (size + 15UL) & ~15UL;
    if (aligned == 0) aligned = 16;
    if (aligned > SLAB_BYTES) return null;

    uint cur = g_regions[slot].head_slab;
    if (cast(ulong)g_slabs[cur].used + aligned > SLAB_BYTES) {
        uint ns = pop_free_slab();
        if (ns == uint.max) return null;
        g_slabs[ns].next_slab = cur;
        g_regions[slot].head_slab = ns;
        g_regions[slot].slab_count++;
        cur = ns;
    }

    ulong offset = cast(ulong)cur * SLAB_BYTES + cast(ulong)g_slabs[cur].used;
    g_slabs[cur].used += cast(uint)aligned;
    g_regions[slot].bytes_allocated += aligned;
    g_stat_allocs++;
    g_stat_bytes += aligned;
    return cast(void*)(&g_mem64_arena[offset]);
}

// Tofte-Talpin outlives invariant: pointer in target_region can only be stored in owner_region if depth(target) <= depth(owner)
int rt_check_outlives(uint owner_slot, uint target_slot) {
    g_stat_escape_checks++;
    if (owner_slot >= MAX_REGIONS || target_slot >= MAX_REGIONS) return 0;
    if (g_regions[owner_slot].active == 0 || g_regions[target_slot].active == 0) return 0;
    return (g_regions[target_slot].depth <= g_regions[owner_slot].depth) ? 1 : 0;
}

uint rt_get_free_slabs() { return g_free_slab_count; }
ulong rt_get_stat_pushed() { return g_stat_regions_pushed; }
ulong rt_get_stat_dropped() { return g_stat_regions_dropped; }
ulong rt_get_stat_reclaimed() { return g_stat_slabs_reclaimed; }
ulong rt_get_stat_allocs() { return g_stat_allocs; }
ulong rt_get_stat_bytes() { return g_stat_bytes; }
ulong rt_get_stat_checks() { return g_stat_escape_checks; }
