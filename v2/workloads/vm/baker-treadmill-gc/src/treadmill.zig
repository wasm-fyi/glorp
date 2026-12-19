const std = @import("std");

pub const MAX_CELLS: usize = 1024;
pub const NULL_REF: u16 = 0xFFFF;
pub const MAX_ROOTS: usize = 32;

pub const ObjTag = enum(u8) {
    pair = 0,
    node4 = 1,
    cycle_link = 2,
    leaf_payload = 3,
};

pub const Cell = struct {
    prev: u16 = 0,
    next: u16 = 0,
    /// Color polarity: 0 or 1 toggles between white and black across flips; 2 = grey; 3 = free
    color_code: u8 = 3,
    tag: ObjTag = .leaf_payload,
    delta_bias: i16 = 0,
    children: [4]u16 = @splat(NULL_REF),
    weight: f64 = 0.0,
    val: i64 = 0,
};

/// Henry Baker's 1992 Real-Time Treadmill:
/// Circular doubly-linked ring partitioned into 4 contiguous clockwise segments:
///   [free_ptr   .. bottom_ptr) : Free cells
///   [bottom_ptr .. scan_ptr)   : Black (scanned / newly allocated)
///   [scan_ptr   .. top_ptr)    : Grey  (shaded, awaiting scan)
///   [top_ptr    .. free_ptr)   : White (unreached / from-space)
pub const TreadmillGC = struct {
    cells: [MAX_CELLS]Cell = @splat(.{}),

    free_ptr: u16 = 0,
    bottom_ptr: u16 = 0,
    scan_ptr: u16 = 0,
    top_ptr: u16 = 0,

    black_code: u8 = 0,
    white_code: u8 = 1,

    free_count: u32 = MAX_CELLS,
    black_count: u32 = 0,
    grey_count: u32 = 0,
    white_count: u32 = 0,

    roots: [MAX_ROOTS]u16 = @splat(NULL_REF),
    num_roots: usize = 0,

    total_allocs: u64 = 0,
    total_flips: u64 = 0,
    total_scans: u64 = 0,
    total_shades: u64 = 0,
    total_reclaimed: u64 = 0,
    barrier_hits: u64 = 0,

    pub fn init(self: *TreadmillGC) void {
        var i: usize = 0;
        while (i < MAX_CELLS) : (i += 1) {
            self.cells[i] = .{
                .prev = @intCast((i + MAX_CELLS - 1) % MAX_CELLS),
                .next = @intCast((i + 1) % MAX_CELLS),
                .color_code = 3,
            };
        }
        // Initially all MAX_CELLS are in Free [free_ptr .. bottom_ptr) where all pointers == 0
        self.free_ptr = 0;
        self.bottom_ptr = 0;
        self.scan_ptr = 0;
        self.top_ptr = 0;
        self.black_code = 0;
        self.white_code = 1;
        self.free_count = MAX_CELLS;
        self.black_count = 0;
        self.grey_count = 0;
        self.white_count = 0;
        self.roots = @splat(NULL_REF);
        self.num_roots = 0;
        self.total_allocs = 0;
        self.total_flips = 0;
        self.total_scans = 0;
        self.total_shades = 0;
        self.total_reclaimed = 0;
        self.barrier_hits = 0;
    }

    pub inline fn isBlack(self: *const TreadmillGC, idx: u16) bool {
        return self.cells[idx].color_code == self.black_code;
    }

    pub inline fn isWhite(self: *const TreadmillGC, idx: u16) bool {
        return self.cells[idx].color_code == self.white_code;
    }

    pub inline fn isGrey(self: *const TreadmillGC, idx: u16) bool {
        return self.cells[idx].color_code == 2;
    }

    /// O(1) move from White [top_ptr .. free_ptr) to Grey [scan_ptr .. top_ptr)
    pub fn shade(self: *TreadmillGC, idx: u16) void {
        if (idx == NULL_REF or idx >= MAX_CELLS) return;
        if (!self.isWhite(idx)) return;

        self.cells[idx].color_code = 2; // Grey
        self.white_count -= 1;
        self.grey_count += 1;
        self.total_shades += 1;

        if (idx == self.top_ptr) {
            // Already at the boundary between Grey and White: simply advance top_ptr!
            self.top_ptr = self.cells[idx].next;
            return;
        }

        // Unlink idx from its position in White [top_ptr .. free_ptr)
        const p = self.cells[idx].prev;
        const n = self.cells[idx].next;
        self.cells[p].next = n;
        self.cells[n].prev = p;
        if (idx == self.free_ptr) {
            // Should never happen for a White cell since free_ptr is start of Free,
            // unless White+Free wrap; guard defensively:
            self.free_ptr = n;
        }

        // Splice idx immediately before top_ptr (end of Grey)
        const tp = self.top_ptr;
        const before_tp = self.cells[tp].prev;
        self.cells[idx].prev = before_tp;
        self.cells[idx].next = tp;
        self.cells[before_tp].next = idx;
        self.cells[tp].prev = idx;

        // If Grey was empty (scan_ptr == top_ptr), scan_ptr (and bottom_ptr if Black is empty)
        // must advance backwards to idx so idx is in Grey rather than Free.
        if (self.scan_ptr == tp) {
            self.scan_ptr = idx;
            if (self.black_count == 0) {
                self.bottom_ptr = idx;
            }
        }
    }

    /// O(1) bounded incremental scan of up to `budget` grey objects
    pub fn step(self: *TreadmillGC, budget: u32) void {
        var remaining = budget;
        while (remaining > 0 and self.grey_count > 0) : (remaining -= 1) {
            const idx = self.scan_ptr;
            // Scan children and shade any White targets
            for (self.cells[idx].children) |ch| {
                if (ch != NULL_REF) {
                    self.shade(ch);
                }
            }
            // Transition idx from Grey -> Black by advancing scan_ptr
            self.cells[idx].color_code = self.black_code;
            self.scan_ptr = self.cells[idx].next;
            self.grey_count -= 1;
            self.black_count += 1;
            self.total_scans += 1;
        }
    }

    /// Dijkstra / Yuasa incremental write barrier when mutating parent[slot] = child
    pub fn writeBarrier(self: *TreadmillGC, parent: u16, slot: usize, child: u16) void {
        self.cells[parent].children[slot] = child;
        if (child != NULL_REF and self.isBlack(parent) and self.isWhite(child)) {
            self.barrier_hits += 1;
            self.shade(child);
        }
    }

    /// O(1) Treadmill Flip:
    /// Finishes any leftover Grey cells, reclaims all White cells into Free in O(1),
    /// swaps black/white color polarity so surviving Black cells become White, and
    /// shades root set!
    pub fn flip(self: *TreadmillGC) void {
        // Ensure collector has finished current transitive mark cycle
        while (self.grey_count > 0) {
            self.step(self.grey_count);
        }

        // Reclaim all White cells [top_ptr .. free_ptr) into Free [free_ptr .. bottom_ptr)
        // in O(1) pointer movement!
        const reclaimed = self.white_count;
        self.total_reclaimed += reclaimed;
        self.free_count += reclaimed;
        self.white_count = 0;
        self.free_ptr = self.top_ptr;

        // Swap Black and White color polarity: all surviving Black cells [bottom_ptr .. scan_ptr)
        // instantly become White [top_ptr .. free_ptr) for the new cycle!
        const old_black = self.black_code;
        self.black_code = self.white_code;
        self.white_code = old_black;

        self.white_count = self.black_count;
        self.black_count = 0;
        self.top_ptr = self.bottom_ptr;
        self.scan_ptr = self.bottom_ptr;
        self.total_flips += 1;

        // Shade root pointers to begin the new mark phase
        var r: usize = 0;
        while (r < self.num_roots) : (r += 1) {
            if (self.roots[r] != NULL_REF) {
                self.shade(self.roots[r]);
            }
        }
    }

    /// Real-time bounded-work allocation: performs `work_k` incremental GC steps,
    /// flipping if Free is empty, then allocates one cell from Free in O(1).
    pub fn alloc(self: *TreadmillGC, tag: ObjTag, val: i64, weight: f64, bias: i16, work_k: u32) ?u16 {
        // Saturating float-to-int dynamic work pacing boost from object weight
        const clamped_w = if (weight < 0.0) 0.0 else if (weight > 4.0) 4.0 else weight;
        const extra_work: u32 = @intFromFloat(clamped_w);
        self.step(work_k + extra_work);

        if (self.free_count == 0) {
            self.flip();
            if (self.free_count == 0) return null;
        }

        // Take cell right before bottom_ptr (tail of Free segment) and move it into Black!
        const idx = self.cells[self.bottom_ptr].prev;
        self.bottom_ptr = idx;
        self.free_count -= 1;
        self.black_count += 1;
        self.total_allocs += 1;

        self.cells[idx].color_code = self.black_code;
        self.cells[idx].tag = tag;
        self.cells[idx].delta_bias = bias;
        self.cells[idx].children = @splat(NULL_REF);
        self.cells[idx].weight = weight;
        self.cells[idx].val = val;

        // Maintain scan_ptr/top_ptr if Black was empty & Grey/White were empty
        if (self.black_count == 1 and self.grey_count == 0 and self.white_count == 0) {
            self.scan_ptr = self.cells[idx].next;
            self.top_ptr = self.scan_ptr;
        }

        return idx;
    }

    pub fn verifyInvariantsCode(self: *const TreadmillGC) u8 {
        if (self.free_count + self.black_count + self.grey_count + self.white_count != MAX_CELLS) {
            return 1;
        }
        var cur: u16 = self.bottom_ptr;
        var b_cnt: u32 = 0;
        while (cur != self.scan_ptr or (b_cnt == 0 and self.black_count == MAX_CELLS)) : (b_cnt += 1) {
            if (b_cnt > MAX_CELLS or self.cells[cur].color_code != self.black_code) return 2;
            cur = self.cells[cur].next;
            if (cur == self.bottom_ptr) break;
        }
        if (b_cnt != self.black_count) return 3;

        cur = self.scan_ptr;
        var g_cnt: u32 = 0;
        while (cur != self.top_ptr or (g_cnt == 0 and self.grey_count == MAX_CELLS)) : (g_cnt += 1) {
            if (g_cnt > MAX_CELLS or self.cells[cur].color_code != 2) return 4;
            cur = self.cells[cur].next;
            if (cur == self.scan_ptr) break;
        }
        if (g_cnt != self.grey_count) return 5;

        cur = self.top_ptr;
        var w_cnt: u32 = 0;
        while (cur != self.free_ptr or (w_cnt == 0 and self.white_count == MAX_CELLS)) : (w_cnt += 1) {
            if (w_cnt > MAX_CELLS or self.cells[cur].color_code != self.white_code) return 6;
            cur = self.cells[cur].next;
            if (cur == self.top_ptr) break;
        }
        if (w_cnt != self.white_count) return 7;
        return 0;
    }

    pub fn verifyInvariants(self: *const TreadmillGC) bool {
        return self.verifyInvariantsCode() == 0;
    }
};
