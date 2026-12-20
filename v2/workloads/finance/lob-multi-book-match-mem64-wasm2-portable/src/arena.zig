const std = @import("std");
const types = @import("types.zig");

const Order = types.Order;
const PriceLevel = types.PriceLevel;
const NULL_IDX = types.NULL_IDX;
const MAX_ORDERS = types.MAX_ORDERS;
const HASH_CAP = types.HASH_CAP;
const MAX_LEVELS = types.MAX_LEVELS;

/// 64-bit Memory64 Order Arena + Open-Addressed Order-ID Index + Price-Level Slab.
/// All storage lives in static wasm64 memory and is deterministically reset via
/// bulk-memory fills at the start of every `benchmark()` invocation.
pub const OrderArena = struct {
    orders: [MAX_ORDERS]Order,
    free_head: u32,
    bump: u32,
    live_count: u64,

    // Open-addressed hash table mapping order_id -> order arena slot (0 = empty, TOMB = deleted)
    hash_keys: [HASH_CAP]u64,
    hash_vals: [HASH_CAP]u32,

    // Price level slab allocator
    levels: [MAX_LEVELS]PriceLevel,
    level_free_stack: [MAX_LEVELS]u32,
    level_free_top: u32,
    level_bump: u32,

    const TOMBSTONE: u64 = 0xFFFF_FFFF_FFFF_FFFF;
    const HASH_MASK: usize = HASH_CAP - 1;

    pub fn reset(self: *OrderArena) void {
        self.free_head = NULL_IDX;
        self.bump = 0;
        self.live_count = 0;
        self.level_free_top = 0;
        self.level_bump = 0;

        // Bulk-memory zeroing of hash keys and level slab
        @memset(&self.hash_keys, 0);
        @memset(&self.hash_vals, NULL_IDX);
    }

    inline fn hashKey(order_id: u64) usize {
        // Fast invertible 64-bit mixing using Zig std.hash.Wyhash finalizer constants
        var x = order_id;
        x ^= x >> 30;
        x *%= 0xbf58476d1ce4e5b9;
        x ^= x >> 27;
        x *%= 0x94d049bb133111eb;
        x ^= x >> 31;
        return @as(usize, @truncate(x)) & HASH_MASK;
    }

    pub fn allocOrder(self: *OrderArena) ?u32 {
        if (self.free_head != NULL_IDX) {
            @branchHint(.unlikely);
            const idx = self.free_head;
            self.free_head = self.orders[idx].next_idx;
            self.live_count += 1;
            return idx;
        }
        if (self.bump >= MAX_ORDERS) {
            @branchHint(.unlikely);
            return null;
        }
        const idx = self.bump;
        self.bump += 1;
        self.live_count += 1;
        return idx;
    }

    pub fn freeOrder(self: *OrderArena, idx: u32) void {
        self.orders[idx].active = 0;
        self.orders[idx].next_idx = self.free_head;
        self.free_head = idx;
        self.live_count -= 1;
    }

    pub fn indexInsert(self: *OrderArena, order_id: u64, slot: u32) void {
        var pos = hashKey(order_id);
        var first_tomb: ?usize = null;
        var probes: usize = 0;
        while (probes < HASH_CAP) : (probes += 1) {
            const k = self.hash_keys[pos];
            if (k == 0) {
                @branchHint(.likely);
                const dst = first_tomb orelse pos;
                self.hash_keys[dst] = order_id;
                self.hash_vals[dst] = slot;
                return;
            }
            if (k == order_id) {
                self.hash_vals[pos] = slot;
                return;
            }
            if (k == TOMBSTONE and first_tomb == null) {
                first_tomb = pos;
            }
            pos = (pos + 1) & HASH_MASK;
        }
    }

    pub fn indexLookup(self: *const OrderArena, order_id: u64) ?u32 {
        var pos = hashKey(order_id);
        var probes: usize = 0;
        while (probes < HASH_CAP) : (probes += 1) {
            const k = self.hash_keys[pos];
            if (k == order_id) {
                @branchHint(.likely);
                return self.hash_vals[pos];
            }
            if (k == 0) {
                return null;
            }
            pos = (pos + 1) & HASH_MASK;
        }
        return null;
    }

    pub fn indexRemove(self: *OrderArena, order_id: u64) void {
        var pos = hashKey(order_id);
        var probes: usize = 0;
        while (probes < HASH_CAP) : (probes += 1) {
            const k = self.hash_keys[pos];
            if (k == order_id) {
                @branchHint(.likely);
                self.hash_keys[pos] = TOMBSTONE;
                self.hash_vals[pos] = NULL_IDX;
                return;
            }
            if (k == 0) return;
            pos = (pos + 1) & HASH_MASK;
        }
    }

    pub fn allocLevel(self: *OrderArena, price: i64) ?u32 {
        var idx: u32 = undefined;
        if (self.level_free_top > 0) {
            self.level_free_top -= 1;
            idx = self.level_free_stack[self.level_free_top];
        } else {
            if (self.level_bump >= MAX_LEVELS) {
                @branchHint(.unlikely);
                return null;
            }
            idx = self.level_bump;
            self.level_bump += 1;
        }
        self.levels[idx] = .{
            .price = price,
            .head_idx = NULL_IDX,
            .tail_idx = NULL_IDX,
            .order_count = 0,
            .visible_qty = 0,
            .hidden_qty = 0,
        };
        return idx;
    }

    pub fn freeLevel(self: *OrderArena, idx: u32) void {
        if (self.level_free_top < MAX_LEVELS) {
            self.level_free_stack[self.level_free_top] = idx;
            self.level_free_top += 1;
        }
    }
};
