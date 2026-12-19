const std = @import("std");

// RFC 6479 / WireGuard 2048-bit sliding anti-replay window (32 x u64 words)
pub const WINDOW_WORDS: usize = 32;
pub const WINDOW_BITS: u64 = 2048;
pub const REJECT_AFTER_MESSAGES: u64 = 0xFFFF_FFFF_FFFF_FFE0;

pub const ReplayResult = enum {
    accepted,
    duplicate,
    too_old,
    exhausted,
};

pub const ReplayWindow = struct {
    last_counter: u64 = 0,
    bitmap: [WINDOW_WORDS]u64 = @splat(0),
    accepted_count: u64 = 0,
    duplicate_count: u64 = 0,
    too_old_count: u64 = 0,
    initialized: bool = false,

    pub fn init() ReplayWindow {
        return .{};
    }

    /// Check & advance only AFTER AEAD authentication succeeds.
    pub fn checkOnly(self: *const ReplayWindow, counter: u64) ReplayResult {
        if (counter >= REJECT_AFTER_MESSAGES) return .exhausted;
        if (!self.initialized) return .accepted;
        if (counter > self.last_counter) return .accepted;
        const diff = self.last_counter - counter;
        if (diff >= WINDOW_BITS) return .too_old;
        const word_idx: usize = @intCast((counter >> 6) & (WINDOW_WORDS - 1));
        const bit_mask = @as(u64, 1) << @as(u6, @truncate(counter & 63));
        if ((self.bitmap[word_idx] & bit_mask) != 0) return .duplicate;
        return .accepted;
    }

    pub fn commit(self: *ReplayWindow, counter: u64) ReplayResult {
        const chk = self.checkOnly(counter);
        switch (chk) {
            .duplicate => {
                self.duplicate_count += 1;
                return .duplicate;
            },
            .too_old => {
                self.too_old_count += 1;
                return .too_old;
            },
            .exhausted => return .exhausted,
            .accepted => {},
        }

        if (!self.initialized) {
            self.initialized = true;
            self.last_counter = counter;
            self.bitmap = @splat(0);
            const word_idx: usize = @intCast((counter >> 6) & (WINDOW_WORDS - 1));
            const bit_mask = @as(u64, 1) << @as(u6, @truncate(counter & 63));
            self.bitmap[word_idx] |= bit_mask;
            self.accepted_count += 1;
            return .accepted;
        }

        if (counter > self.last_counter) {
            const top_word = self.last_counter >> 6;
            const new_top_word = counter >> 6;
            const word_diff = new_top_word - top_word;

            if (word_diff >= WINDOW_WORDS) {
                // Vectorized clear of entire 2048-bit bitmap using SIMD128 stores
                const zero_vec: @Vector(2, u64) = .{ 0, 0 };
                var w: usize = 0;
                while (w < WINDOW_WORDS) : (w += 2) {
                    const ptr: *@Vector(2, u64) = @ptrCast(@alignCast(&self.bitmap[w]));
                    ptr.* = zero_vec;
                }
            } else if (word_diff > 0) {
                var step: u64 = 1;
                while (step <= word_diff) : (step += 1) {
                    const clear_idx: usize = @intCast((top_word + step) & (WINDOW_WORDS - 1));
                    self.bitmap[clear_idx] = 0;
                }
            }
            self.last_counter = counter;
        }

        const word_idx: usize = @intCast((counter >> 6) & (WINDOW_WORDS - 1));
        const bit_mask = @as(u64, 1) << @as(u6, @truncate(counter & 63));
        self.bitmap[word_idx] |= bit_mask;
        self.accepted_count += 1;
        return .accepted;
    }

    pub fn popcount(self: *const ReplayWindow) u32 {
        var total: u32 = 0;
        for (self.bitmap) |w| {
            total += @popCount(w);
        }
        return total;
    }
};
