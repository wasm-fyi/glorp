const std = @import("std");

pub const MAX_ORDER: usize = 20; // Order 0 = 4 KiB, Order 20 = 4 GiB
pub const PAGE_SHIFT: u6 = 12;
pub const PAGE_SIZE: u64 = 1 << PAGE_SHIFT;
pub const MAX_NODES: usize = 2048;

// Hierarchical XOR buddy pair-bitmaps for orders 0..19:
// Total pairs across orders 0..19 = 2^19 + 2^18 + ... + 1 = 2^20 - 1 = 1,048,575 bits = 16,384 u64 words (128 KiB).
const BITMAP_WORDS: usize = 16384;

const FreeNode = struct {
    addr: u64,
    next: i32,
    prev: i32,
    in_use: bool,
};

pub const BuddyAllocator = struct {
    // pair_bits[order_offset(order) + (pair_idx >> 6)] holds XOR of (left_free ^ right_free)
    pair_bits: [BITMAP_WORDS]u64,
    heads: [MAX_ORDER + 1]i32,
    nodes: [MAX_NODES]FreeNode,
    free_node_head: i32,
    allocated_bytes: u64,
    split_count: u64,
    coalesce_count: u64,

    pub fn init(self: *BuddyAllocator) void {
        @memset(&self.pair_bits, 0);
        for (&self.heads) |*h| {
            h.* = -1;
        }
        for (0..MAX_NODES) |i| {
            self.nodes[i] = .{
                .addr = 0,
                .next = if (i + 1 < MAX_NODES) @intCast(i + 1) else -1,
                .prev = -1,
                .in_use = false,
            };
        }
        self.free_node_head = 0;
        self.allocated_bytes = 0;
        self.split_count = 0;
        self.coalesce_count = 0;

        // Seed root order-20 block (4 GiB address space starting at 0)
        self.pushFree(MAX_ORDER, 0);
    }

    inline fn orderBitBase(order: usize) usize {
        // Order 0 has 2^19 pairs, Order 1 has 2^18 pairs, ..., Order 19 has 1 pair.
        // Sum of pairs for orders < order = 2^20 - 2^(20 - order).
        return (@as(usize, 1) << 20) - (@as(usize, 1) << (20 - @as(u5, @intCast(order))));
    }

    fn togglePairBit(self: *BuddyAllocator, order: usize, block_idx: u64) bool {
        const pair_idx: usize = @intCast(block_idx >> 1);
        const bit_pos: usize = orderBitBase(order) + pair_idx;
        const word_idx = bit_pos >> 6;
        const mask = @as(u64, 1) << @intCast(bit_pos & 63);
        self.pair_bits[word_idx] ^= mask;
        // Returns true if bit became 0 (both buddies are now in the same state -> coalesce!)
        return (self.pair_bits[word_idx] & mask) == 0;
    }

    fn allocNode(self: *BuddyAllocator) ?i32 {
        const idx = self.free_node_head;
        if (idx < 0) {
            @branchHint(.unlikely);
            return null;
        }
        const uidx: usize = @intCast(idx);
        self.free_node_head = self.nodes[uidx].next;
        self.nodes[uidx].in_use = true;
        self.nodes[uidx].prev = -1;
        self.nodes[uidx].next = -1;
        return idx;
    }

    fn releaseNode(self: *BuddyAllocator, idx: i32) void {
        const uidx: usize = @intCast(idx);
        self.nodes[uidx].in_use = false;
        self.nodes[uidx].next = self.free_node_head;
        self.nodes[uidx].prev = -1;
        self.free_node_head = idx;
    }

    fn pushFree(self: *BuddyAllocator, order: usize, addr: u64) void {
        const nidx = self.allocNode() orelse return;
        const uidx: usize = @intCast(nidx);
        const old_head = self.heads[order];
        self.nodes[uidx].addr = addr;
        self.nodes[uidx].prev = -1;
        self.nodes[uidx].next = old_head;
        if (old_head >= 0) {
            self.nodes[@intCast(old_head)].prev = nidx;
        }
        self.heads[order] = nidx;
    }

    fn popFree(self: *BuddyAllocator, order: usize) ?u64 {
        const head = self.heads[order];
        if (head < 0) return null;
        const uidx: usize = @intCast(head);
        const addr = self.nodes[uidx].addr;
        const nxt = self.nodes[uidx].next;
        self.heads[order] = nxt;
        if (nxt >= 0) {
            self.nodes[@intCast(nxt)].prev = -1;
        }
        self.releaseNode(head);
        return addr;
    }

    fn removeFreeAddr(self: *BuddyAllocator, order: usize, target_addr: u64) bool {
        var cur = self.heads[order];
        while (cur >= 0) {
            const ucur: usize = @intCast(cur);
            if (self.nodes[ucur].addr == target_addr) {
                const prv = self.nodes[ucur].prev;
                const nxt = self.nodes[ucur].next;
                if (prv >= 0) {
                    self.nodes[@intCast(prv)].next = nxt;
                } else {
                    self.heads[order] = nxt;
                }
                if (nxt >= 0) {
                    self.nodes[@intCast(nxt)].prev = prv;
                }
                self.releaseNode(cur);
                return true;
            }
            cur = self.nodes[ucur].next;
        }
        return false;
    }

    pub fn allocOrder(self: *BuddyAllocator, req_order: usize) ?u64 {
        if (req_order > MAX_ORDER) {
            @branchHint(.unlikely);
            return null;
        }
        var o = req_order;
        while (o <= MAX_ORDER) : (o += 1) {
            if (self.heads[o] >= 0) {
                @branchHint(.likely);
                const addr = self.popFree(o).?;
                if (o < MAX_ORDER) {
                    const bidx = addr >> @intCast(PAGE_SHIFT + @as(u6, @intCast(o)));
                    _ = self.togglePairBit(o, bidx);
                }
                while (o > req_order) {
                    o -= 1;
                    self.split_count += 1;
                    const half_size: u64 = PAGE_SIZE << @intCast(o);
                    const buddy_addr = addr + half_size;
                    self.pushFree(o, buddy_addr);
                    const bidx = addr >> @intCast(PAGE_SHIFT + @as(u6, @intCast(o)));
                    _ = self.togglePairBit(o, bidx);
                }
                self.allocated_bytes += PAGE_SIZE << @intCast(req_order);
                return addr;
            }
        }
        return null;
    }

    pub fn freeOrder(self: *BuddyAllocator, addr_in: u64, order_in: usize) void {
        var addr = addr_in;
        var order = order_in;
        self.allocated_bytes -= PAGE_SIZE << @intCast(order);

        while (order < MAX_ORDER) {
            const shift: u6 = @intCast(PAGE_SHIFT + @as(u6, @intCast(order)));
            const bidx = addr >> shift;
            const pair_is_zero = self.togglePairBit(order, bidx);
            if (!pair_is_zero) {
                @branchHint(.unlikely);
                break;
            }
            const buddy_addr = addr ^ (PAGE_SIZE << @intCast(order));
            if (!self.removeFreeAddr(order, buddy_addr)) {
                // Undo toggle if buddy wasn't free (defensive guard)
                _ = self.togglePairBit(order, bidx);
                break;
            }
            self.coalesce_count += 1;
            addr = @min(addr, buddy_addr);
            order += 1;
        }
        self.pushFree(order, addr);
    }

    pub fn isFullyCoalesced(self: *const BuddyAllocator) bool {
        if (self.allocated_bytes != 0) return false;
        if (self.heads[MAX_ORDER] < 0) return false;
        for (0..MAX_ORDER) |o| {
            if (self.heads[o] >= 0) return false;
        }
        return true;
    }
};
