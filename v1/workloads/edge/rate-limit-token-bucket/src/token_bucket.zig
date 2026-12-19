const std = @import("std");

pub const MAX_POLICIES = 8;

pub const Policy = struct {
    capacity_q32: u64,
    refill_per_us_q32: u64,
    burst: u32,
};

pub const SlotState = enum(u8) {
    empty = 0,
    occupied = 1,
    tombstone = 2,
};

pub const BucketSlot = struct {
    key_id: u64,
    policy_id: u32,
    state: SlotState,
    tokens_q32: u64,
    last_refill_us: u64,
    allowed_hits: u32,
    denied_hits: u32,
};

pub const Decision = struct {
    allowed: bool,
    remaining_tokens: u32,
    frac_q32: u32,
    retry_after_us: u64,
};

pub const TokenBucketLimiter = struct {
    policies: [MAX_POLICIES]Policy,
    num_policies: usize,
    slots: []BucketSlot,
    mask: usize,
    live_entries: u32,
    evictions: u32,

    pub fn init(alloc: std.mem.Allocator, capacity_pow2: usize) !TokenBucketLimiter {
        std.debug.assert(std.math.isPowerOfTwo(capacity_pow2));
        const slots = try alloc.alloc(BucketSlot, capacity_pow2);
        for (slots) |*s| {
            s.* = .{
                .key_id = 0,
                .policy_id = 0,
                .state = .empty,
                .tokens_q32 = 0,
                .last_refill_us = 0,
                .allowed_hits = 0,
                .denied_hits = 0,
            };
        }
        return .{
            .policies = undefined,
            .num_policies = 0,
            .slots = slots,
            .mask = capacity_pow2 - 1,
            .live_entries = 0,
            .evictions = 0,
        };
    }

    pub fn addPolicy(self: *TokenBucketLimiter, tokens_per_sec: u64, burst: u32) ?u32 {
        if (self.num_policies >= MAX_POLICIES or burst == 0 or tokens_per_sec == 0) return null;
        const rate_q32: u64 = @intCast((@as(u128, tokens_per_sec) << 32) / 1_000_000);
        if (rate_q32 == 0) return null;
        const id: u32 = @intCast(self.num_policies);
        self.policies[self.num_policies] = .{
            .capacity_q32 = @as(u64, burst) << 32,
            .refill_per_us_q32 = rate_q32,
            .burst = burst,
        };
        self.num_policies += 1;
        return id;
    }

    fn hashKey(key_id: u64, policy_id: u32) u64 {
        var buf: [12]u8 = undefined;
        std.mem.writeInt(u64, buf[0..8], key_id, .little);
        std.mem.writeInt(u32, buf[8..12], policy_id, .little);
        return std.hash.Wyhash.hash(0x9e3779b97f4a7c15, &buf);
    }

    fn refillSlot(slot: *BucketSlot, pol: Policy, now_us: u64) void {
        if (now_us > slot.last_refill_us) {
            const dt = now_us - slot.last_refill_us;
            const accrued: u128 = @as(u128, dt) * @as(u128, pol.refill_per_us_q32);
            const sum: u128 = @as(u128, slot.tokens_q32) + accrued;
            slot.tokens_q32 = @intCast(@min(sum, @as(u128, pol.capacity_q32)));
            slot.last_refill_us = now_us;
        }
    }

    fn isFullAt(slot: BucketSlot, pol: Policy, now_us: u64) bool {
        if (now_us <= slot.last_refill_us) return slot.tokens_q32 >= pol.capacity_q32;
        const dt = now_us - slot.last_refill_us;
        const accrued: u128 = @as(u128, dt) * @as(u128, pol.refill_per_us_q32);
        return @as(u128, slot.tokens_q32) + accrued >= @as(u128, pol.capacity_q32);
    }

    fn findOrInsert(self: *TokenBucketLimiter, key_id: u64, policy_id: u32, now_us: u64) ?usize {
        const start: usize = @intCast(hashKey(key_id, policy_id) & self.mask);
        var reclaim_idx: ?usize = null;

        for (0..self.slots.len) |probe| {
            const idx = (start + probe) & self.mask;
            const st = self.slots[idx].state;
            if (st == .empty) {
                const target = reclaim_idx orelse idx;
                if (self.slots[target].state == .occupied) {
                    self.evictions += 1;
                } else {
                    self.live_entries += 1;
                }
                self.slots[target] = .{
                    .key_id = key_id,
                    .policy_id = policy_id,
                    .state = .occupied,
                    .tokens_q32 = self.policies[policy_id].capacity_q32,
                    .last_refill_us = now_us,
                    .allowed_hits = 0,
                    .denied_hits = 0,
                };
                return target;
            }
            if (st == .occupied) {
                if (self.slots[idx].key_id == key_id and self.slots[idx].policy_id == policy_id) {
                    return idx;
                }
                if (reclaim_idx == null and probe >= 4) {
                    const slot_pol = self.policies[self.slots[idx].policy_id];
                    if (isFullAt(self.slots[idx], slot_pol, now_us)) {
                        reclaim_idx = idx;
                    }
                }
            } else if (reclaim_idx == null) {
                reclaim_idx = idx;
            }
        }

        if (reclaim_idx) |target| {
            if (self.slots[target].state == .occupied) {
                self.evictions += 1;
            } else {
                self.live_entries += 1;
            }
            self.slots[target] = .{
                .key_id = key_id,
                .policy_id = policy_id,
                .state = .occupied,
                .tokens_q32 = self.policies[policy_id].capacity_q32,
                .last_refill_us = now_us,
                .allowed_hits = 0,
                .denied_hits = 0,
            };
            return target;
        }
        return null;
    }

    pub fn check(self: *TokenBucketLimiter, key_id: u64, policy_id: u32, now_us: u64, cost: u32) Decision {
        if (policy_id >= self.num_policies or cost == 0) {
            return .{ .allowed = false, .remaining_tokens = 0, .frac_q32 = 0, .retry_after_us = 0 };
        }
        const idx = self.findOrInsert(key_id, policy_id, now_us) orelse {
            return .{ .allowed = false, .remaining_tokens = 0, .frac_q32 = 0, .retry_after_us = 0 };
        };

        const pol = self.policies[policy_id];
        const slot = &self.slots[idx];
        refillSlot(slot, pol, now_us);

        const cost_q32: u64 = @as(u64, cost) << 32;
        if (slot.tokens_q32 >= cost_q32) {
            slot.tokens_q32 -= cost_q32;
            slot.allowed_hits += 1;
            return .{
                .allowed = true,
                .remaining_tokens = @intCast(slot.tokens_q32 >> 32),
                .frac_q32 = @truncate(slot.tokens_q32),
                .retry_after_us = 0,
            };
        } else {
            slot.denied_hits += 1;
            const deficit: u64 = cost_q32 - slot.tokens_q32;
            const rate: u128 = pol.refill_per_us_q32;
            const retry: u64 = @intCast((@as(u128, deficit) + rate - 1) / rate);
            return .{
                .allowed = false,
                .remaining_tokens = @intCast(slot.tokens_q32 >> 32),
                .frac_q32 = @truncate(slot.tokens_q32),
                .retry_after_us = retry,
            };
        }
    }
};
