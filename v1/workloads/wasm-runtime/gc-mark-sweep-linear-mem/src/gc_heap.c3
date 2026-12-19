module gc_heap;

import bitmap;

const uint GRANULE_SIZE = 16;
const uint TOTAL_GRANULES = 16384; // 256 KiB linear-memory GC arena
const uint ARENA_BYTES = TOTAL_GRANULES * GRANULE_SIZE;
const uint NUM_CLASSES = 9; // 8 small segregated classes + 1 large coalesced class
const uint NULL_GRANULE = 0xFFFFFFFF;
const uint MAX_ROOTS = 512;
const uint MARK_STACK_CAP = 1024;

const uint MAGIC_ALLOC = 0x4743414C; // "GCAL"
const uint MAGIC_FREE  = 0x47434652; // "GCFR"

// Minimum block granules per segregated size class (includes 1-granule 16B header)
const uint[8] CLASS_MIN_GRANULES = { 2, 3, 4, 5, 7, 9, 17, 33 };

struct BlockHeader {
    uint magic;
    uint granules;
    uint user_bytes;
    uint next_free; // granule index when free, or object tag/flags when allocated
}

struct GcStats {
    uint collections;
    uint alloc_objs;
    uint alloc_bytes;
    uint reclaimed_objs;
    uint reclaimed_bytes;
    uint coalesced_merges;
    uint splits;
    uint conservative_marks;
    uint interior_marks;
    uint mark_overflows;
    uint decoy_rejections;
}

struct GcHeap {
    char[ARENA_BYTES] arena @align(16);
    bitmap::GranuleBitmap alloc_map;
    bitmap::GranuleBitmap mark_map;
    uint[NUM_CLASSES] free_heads;
    uint[MAX_ROOTS] root_stack;
    uint root_top;
    uint[MARK_STACK_CAP] mark_stack;
    uint mark_sp;
    bool mark_overflow;
    GcStats stats;
}

fn uint class_for_granules(uint g) {
    for (uint c = 0; c < 8; c++) {
        if (g <= CLASS_MIN_GRANULES[c]) {
            return c;
        }
    }
    return 8;
}

fn BlockHeader* GcHeap.hdr_at(&self, uint g) {
    return (BlockHeader*)(&self.arena[(usz)g * GRANULE_SIZE]);
}

fn void* GcHeap.payload_at(&self, uint g) {
    return (void*)(&self.arena[(usz)(g + 1) * GRANULE_SIZE]);
}

fn uint GcHeap.arena_start_addr(&self) {
    return (uint)(usz)(&self.arena[0]);
}

fn uint GcHeap.arena_end_addr(&self) {
    return self.arena_start_addr() + ARENA_BYTES;
}

fn void GcHeap.push_free(&self, uint g, uint granules) {
    BlockHeader* h = self.hdr_at(g);
    uint c = class_for_granules(granules);
    h.magic = MAGIC_FREE;
    h.granules = granules;
    h.user_bytes = 0;
    h.next_free = self.free_heads[c];
    self.free_heads[c] = g;
}

fn void GcHeap.reset(&self) {
    self.alloc_map.clear_all();
    self.mark_map.clear_all();
    for (uint i = 0; i < NUM_CLASSES; i++) {
        self.free_heads[i] = NULL_GRANULE;
    }
    for (uint i = 0; i < MAX_ROOTS; i++) {
        self.root_stack[i] = 0;
    }
    self.root_top = 0;
    self.mark_sp = 0;
    self.mark_overflow = false;
    self.stats = {};

    // Zero arena and initialize single spanning free block
    for (uint i = 0; i < ARENA_BYTES; i += 4) {
        uint* p = (uint*)(&self.arena[i]);
        *p = 0;
    }
    self.push_free(0, TOTAL_GRANULES);
}

fn uint GcHeap.push_root(&self, uint val) {
    if (self.root_top >= MAX_ROOTS) return MAX_ROOTS - 1;
    uint idx = self.root_top;
    self.root_stack[idx] = val;
    self.root_top += 1;
    return idx;
}

fn void GcHeap.set_root(&self, uint idx, uint val) {
    if (idx < MAX_ROOTS) {
        self.root_stack[idx] = val;
    }
}

fn void GcHeap.pop_roots(&self, uint new_top) {
    if (new_top <= self.root_top) {
        for (uint i = new_top; i < self.root_top; i++) {
            self.root_stack[i] = 0;
        }
        self.root_top = new_top;
    }
}

fn void GcHeap.push_mark(&self, uint hdr_g) {
    if (self.mark_map.test_bit(hdr_g)) return;
    self.mark_map.set_bit(hdr_g);
    self.stats.conservative_marks += 1;
    if (self.mark_sp < MARK_STACK_CAP) {
        self.mark_stack[self.mark_sp] = hdr_g;
        self.mark_sp += 1;
    } else {
        self.mark_overflow = true;
        self.stats.mark_overflows += 1;
    }
}

fn void GcHeap.conservative_try_mark(&self, uint cand) {
    uint start = self.arena_start_addr();
    uint end = self.arena_end_addr();
    if (cand < start || cand >= end) {
        if (cand != 0) self.stats.decoy_rejections += 1;
        return;
    }
    uint g = (cand - start) >> 4;
    if (g == 0) {
        self.stats.decoy_rejections += 1;
        return;
    }

    // Fast path: direct pointer to object payload -> header is at g - 1
    if (self.alloc_map.test_bit(g - 1)) {
        BlockHeader* h = self.hdr_at(g - 1);
        if (h.magic == MAGIC_ALLOC) {
            self.push_mark(g - 1);
            return;
        }
    }

    // Conservative interior-pointer scan: walk backwards up to 40 granules
    uint min_g = g > 40 ? g - 40 : 0;
    uint probe = g;
    while (probe > min_g) {
        probe -= 1;
        if (self.alloc_map.test_bit(probe)) {
            BlockHeader* h = self.hdr_at(probe);
            if (h.magic == MAGIC_ALLOC && g > probe && g < probe + h.granules) {
                self.stats.interior_marks += 1;
                self.push_mark(probe);
                return;
            }
            break;
        }
    }
    self.stats.decoy_rejections += 1;
}

fn void GcHeap.scan_object(&self, uint hdr_g) {
    BlockHeader* h = self.hdr_at(hdr_g);
    uint payload_words = h.user_bytes >> 2;
    uint* words = (uint*)self.payload_at(hdr_g);
    for (uint i = 0; i < payload_words; i++) {
        uint w = words[i];
        if (w != 0) {
            self.conservative_try_mark(w);
        }
    }
}

fn void GcHeap.drain_mark_stack(&self) {
    while (true) {
        while (self.mark_sp > 0) {
            self.mark_sp -= 1;
            uint g = self.mark_stack[self.mark_sp];
            self.scan_object(g);
        }
        if (!self.mark_overflow) break;
        // Fallback linear rescan on mark-stack overflow
        self.mark_overflow = false;
        uint g = 0;
        while (g < TOTAL_GRANULES) {
            BlockHeader* h = self.hdr_at(g);
            if (h.granules == 0) break;
            if (h.magic == MAGIC_ALLOC && self.mark_map.test_bit(g)) {
                self.scan_object(g);
            }
            g += h.granules;
        }
    }
}

fn void GcHeap.sweep_and_coalesce(&self) {
    for (uint c = 0; c < NUM_CLASSES; c++) {
        self.free_heads[c] = NULL_GRANULE;
    }

    uint g = 0;
    while (g < TOTAL_GRANULES) {
        BlockHeader* h = self.hdr_at(g);
        uint span = h.granules;
        if (span == 0) break;

        if (h.magic == MAGIC_ALLOC) {
            if (self.mark_map.test_bit(g)) {
                g += span;
                continue;
            }
            // Reclaim unmarked object & scrub payload
            self.alloc_map.clear_bit(g);
            self.stats.reclaimed_objs += 1;
            self.stats.reclaimed_bytes += span * GRANULE_SIZE;
            uint* pw = (uint*)self.payload_at(g);
            uint words = (span - 1) * (GRANULE_SIZE / 4);
            for (uint w = 0; w < words; w++) {
                pw[w] = 0;
            }
            h.magic = MAGIC_FREE;
        }

        // Coalesce all contiguous free blocks following g
        uint merged = span;
        while (g + merged < TOTAL_GRANULES) {
            BlockHeader* nxt = self.hdr_at(g + merged);
            if (nxt.granules == 0) break;
            if (nxt.magic == MAGIC_FREE) {
                merged += nxt.granules;
                nxt.magic = 0;
                nxt.granules = 0;
                self.stats.coalesced_merges += 1;
            } else if (nxt.magic == MAGIC_ALLOC && !self.mark_map.test_bit(g + merged)) {
                uint nspan = nxt.granules;
                self.alloc_map.clear_bit(g + merged);
                self.stats.reclaimed_objs += 1;
                self.stats.reclaimed_bytes += nspan * GRANULE_SIZE;
                uint* pw = (uint*)self.payload_at(g + merged);
                uint words = (nspan - 1) * (GRANULE_SIZE / 4);
                for (uint w = 0; w < words; w++) {
                    pw[w] = 0;
                }
                nxt.magic = 0;
                nxt.granules = 0;
                merged += nspan;
                self.stats.coalesced_merges += 1;
            } else {
                break;
            }
        }
        self.push_free(g, merged);
        g += merged;
    }
}

fn void GcHeap.collect(&self) {
    self.mark_map.clear_all();
    self.mark_sp = 0;
    self.mark_overflow = false;

    // 1. Conservative root-stack scan
    for (uint i = 0; i < self.root_top; i++) {
        uint val = self.root_stack[i];
        if (val != 0) {
            self.conservative_try_mark(val);
        }
    }

    // 2. Iterative transitive mark traversal
    self.drain_mark_stack();

    // 3. Sweep & coalesce into segregated free lists
    self.sweep_and_coalesce();
    self.stats.collections += 1;
}

fn void* GcHeap.try_alloc_internal(&self, uint need_granules, uint user_bytes, uint tag) {
    uint start_c = class_for_granules(need_granules);
    for (uint c = start_c; c < NUM_CLASSES; c++) {
        uint prev = NULL_GRANULE;
        uint cur = self.free_heads[c];
        while (cur != NULL_GRANULE) {
            BlockHeader* h = self.hdr_at(cur);
            if (h.magic == MAGIC_FREE && h.granules >= need_granules) {
                // Unlink cur from free list c
                if (prev == NULL_GRANULE) {
                    self.free_heads[c] = h.next_free;
                } else {
                    self.hdr_at(prev).next_free = h.next_free;
                }
                uint rem = h.granules - need_granules;
                if (rem >= 2) {
                    self.push_free(cur + need_granules, rem);
                    h.granules = need_granules;
                    self.stats.splits += 1;
                }
                h.magic = MAGIC_ALLOC;
                h.user_bytes = user_bytes;
                h.next_free = tag;
                self.alloc_map.set_bit(cur);

                uint* pw = (uint*)self.payload_at(cur);
                uint words = (h.granules - 1) * (GRANULE_SIZE / 4);
                for (uint w = 0; w < words; w++) {
                    pw[w] = 0;
                }
                self.stats.alloc_objs += 1;
                self.stats.alloc_bytes += h.granules * GRANULE_SIZE;
                return self.payload_at(cur);
            }
            prev = cur;
            cur = h.next_free;
        }
    }
    return null;
}

fn void* GcHeap.alloc(&self, uint bytes, uint tag) {
    uint req = bytes < 16 ? 16 : ((bytes + 15) & ~15u);
    uint need_granules = 1 + (req >> 4);
    void* p = self.try_alloc_internal(need_granules, req, tag);
    if (p != null) return p;

    self.collect();
    return self.try_alloc_internal(need_granules, req, tag);
}
