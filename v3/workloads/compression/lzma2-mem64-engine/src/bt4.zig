const std = @import("std");

pub const kHash2Size: usize = 1 << 10;
pub const kHash3Size: usize = 1 << 16;
pub const kHash4Size: usize = 1 << 16;
pub const kDictSize: usize = 1 << 16; // 64 KiB cyclic dictionary window in memory64 arena
pub const kDictMask: usize = kDictSize - 1;
pub const kMaxMatchLen: u32 = 273;
pub const kCutValue: u32 = 48;

pub const Match = struct {
    len: u32,
    dist: u32, // 0-based LZMA distance (actual byte distance = dist + 1)
};

/// Compile-time IEEE CRC32 table used by standard LZMA BT4 hash function.
const CrcTable: [256]u32 = blk: {
    @setEvalBranchQuota(10000);
    var t: [256]u32 = undefined;
    var i: u32 = 0;
    while (i < 256) : (i += 1) {
        var r: u32 = i;
        var j: u32 = 0;
        while (j < 8) : (j += 1) {
            if ((r & 1) != 0) {
                r = (r >> 1) ^ 0xEDB8_8320;
            } else {
                r >>= 1;
            }
        }
        t[i] = r;
    }
    break :blk t;
};

/// Binary-Tree BT4 matchfinder operating over a 64-bit (`usize` = u64 in wasm64)
/// dictionary arena. Maintains 2-byte, 3-byte, and 4-byte hash chains plus a
/// lexicographically ordered suffix binary tree (`son[2 * kDictSize]`).
pub const Bt4MatchFinder = struct {
    hash2: [kHash2Size]u32,
    hash3: [kHash3Size]u32,
    hash4: [kHash4Size]u32,
    /// Binary tree children for cyclic dictionary slot `c`:
    /// `son[c * 2]` = left (smaller suffix), `son[c * 2 + 1]` = right (larger suffix).
    son: [kDictSize * 2]u32,

    /// Current absolute stream position (1-based; 0 = empty/nil sentinel).
    pos: u32,
    /// Cyclic index inside `son` (`0 .. kDictSize - 1`).
    cyclic_pos: usize,
    /// Number of valid bytes available in the sliding history.
    history_len: u32,
    /// Telemetry counters for matchfinder diagnostics.
    total_tree_steps: u64,
    total_matches_found: u64,

    pub fn reset(self: *Bt4MatchFinder) void {
        @memset(&self.hash2, 0);
        @memset(&self.hash3, 0);
        @memset(&self.hash4, 0);
        @memset(&self.son, 0);
        self.pos = 1;
        self.cyclic_pos = 0;
        self.history_len = 0;
    }

    pub fn resetStats(self: *Bt4MatchFinder) void {
        self.total_tree_steps = 0;
        self.total_matches_found = 0;
    }

    /// Find longest matches at `buf[cur_off .. buf_end]` in strictly increasing
    /// length order while inserting `cur_off` into the BT4 binary tree.
    pub fn getMatches(
        self: *Bt4MatchFinder,
        buf: []const u8,
        cur_off: usize,
        buf_end: usize,
        out_matches: []Match,
    ) usize {
        const avail_usize = buf_end - cur_off;
        if (avail_usize < 4) {
            @branchHint(.unlikely);
            self.advancePos();
            return 0;
        }
        const len_limit: u32 = @intCast(@min(avail_usize, kMaxMatchLen));

        const cur_pos = self.pos;
        const max_dist: u32 = @min(self.history_len, @as(u32, kDictSize - 1));
        const pos_limit: u32 = if (cur_pos > max_dist) cur_pos - max_dist else 1;

        const b0: u32 = buf[cur_off];
        const b1: u32 = buf[cur_off + 1];
        const b2: u32 = buf[cur_off + 2];
        const b3: u32 = buf[cur_off + 3];

        const temp = CrcTable[b0] ^ b1;
        const h2: usize = temp & (kHash2Size - 1);
        const h3: usize = (temp ^ (b2 << 8)) & (kHash3Size - 1);
        const h4: usize = (temp ^ (b2 << 8) ^ (CrcTable[b3] << 5)) & (kHash4Size - 1);

        const match2_pos = self.hash2[h2];
        const match3_pos = self.hash3[h3];
        var cur_match = self.hash4[h4];

        self.hash2[h2] = cur_pos;
        self.hash3[h3] = cur_pos;
        self.hash4[h4] = cur_pos;

        var count: usize = 0;
        var max_len: u32 = 1;

        // Probe 2-byte hash
        if (match2_pos >= pos_limit and match2_pos < cur_pos) {
            const dist2: u32 = cur_pos - match2_pos;
            const ref_off = cur_off - @as(usize, dist2);
            if (buf[ref_off] == buf[cur_off] and buf[ref_off + 1] == buf[cur_off + 1]) {
                max_len = 2;
                if (count < out_matches.len) {
                    out_matches[count] = .{ .len = 2, .dist = dist2 - 1 };
                    count += 1;
                }
            }
        }

        // Probe 3-byte hash
        if (match3_pos >= pos_limit and match3_pos < cur_pos and match3_pos != match2_pos) {
            const dist3: u32 = cur_pos - match3_pos;
            const ref_off = cur_off - @as(usize, dist3);
            if (buf[ref_off] == buf[cur_off] and
                buf[ref_off + 1] == buf[cur_off + 1] and
                buf[ref_off + 2] == buf[cur_off + 2])
            {
                var l3: u32 = 3;
                while (l3 < len_limit and buf[ref_off + l3] == buf[cur_off + l3]) : (l3 += 1) {}
                if (l3 > max_len) {
                    max_len = l3;
                    if (count < out_matches.len) {
                        out_matches[count] = .{ .len = l3, .dist = dist3 - 1 };
                        count += 1;
                    }
                }
            }
        }

        // If 2-byte match actually extends past 2 bytes, check its true length
        if (count > 0 and out_matches[0].len == 2) {
            const d0 = out_matches[0].dist + 1;
            const ref0 = cur_off - @as(usize, d0);
            var l2: u32 = 2;
            while (l2 < len_limit and buf[ref0 + l2] == buf[cur_off + l2]) : (l2 += 1) {}
            if (l2 > max_len) {
                out_matches[0].len = l2;
                max_len = l2;
                count = 1;
            }
        }

        // Traverse & rebalance BT4 binary tree
        // Slot 0 = left child (< node), Slot 1 = right child (>= node)
        var ptr1: usize = self.cyclic_pos * 2; // left pointer slot (suffixes < cur)
        var ptr0: usize = self.cyclic_pos * 2 + 1; // right pointer slot (suffixes >= cur)
        var len0: u32 = 0;
        var len1: u32 = 0;
        var depth: u32 = kCutValue;

        while (true) {
            if (cur_match < pos_limit or cur_match >= cur_pos or depth == 0) {
                self.son[ptr0] = 0;
                self.son[ptr1] = 0;
                break;
            }
            depth -= 1;
            self.total_tree_steps += 1;

            const delta: u32 = cur_pos - cur_match;
            const cyclic_match: usize = (self.cyclic_pos +% kDictSize -% @as(usize, delta)) & kDictMask;
            const pair_idx: usize = cyclic_match * 2;
            const ref_off: usize = cur_off - @as(usize, delta);

            var len: u32 = @min(len0, len1);
            if (buf[ref_off + len] == buf[cur_off + len]) {
                len += 1;
                while (len < len_limit and buf[ref_off + len] == buf[cur_off + len]) : (len += 1) {}
                if (len > max_len) {
                    max_len = len;
                    if (count < out_matches.len) {
                        out_matches[count] = .{ .len = len, .dist = delta - 1 };
                        count += 1;
                    }
                    if (len == len_limit) {
                        // Exact max-length match found: splice children directly
                        self.son[ptr1] = self.son[pair_idx];
                        self.son[ptr0] = self.son[pair_idx + 1];
                        break;
                    }
                }
            }

            if (buf[ref_off + len] < buf[cur_off + len]) {
                self.son[ptr1] = cur_match;
                ptr1 = pair_idx + 1;
                cur_match = self.son[ptr1];
                len1 = len;
            } else {
                self.son[ptr0] = cur_match;
                ptr0 = pair_idx;
                cur_match = self.son[ptr0];
                len0 = len;
            }
        }

        self.total_matches_found += count;
        self.advancePos();
        return count;
    }

    /// Insert `num` skipped positions into the BT4 hashes & binary tree without
    /// collecting matches.
    pub fn skip(self: *Bt4MatchFinder, buf: []const u8, start_off: usize, buf_end: usize, num: usize) void {
        var step: usize = 0;
        while (step < num) : (step += 1) {
            const cur_off = start_off + step;
            const avail_usize = buf_end - cur_off;
            if (avail_usize < 4) {
                @branchHint(.unlikely);
                self.advancePos();
                continue;
            }
            const len_limit: u32 = @intCast(@min(avail_usize, kMaxMatchLen));
            const cur_pos = self.pos;
            const max_dist: u32 = @min(self.history_len, @as(u32, kDictSize - 1));
            const pos_limit: u32 = if (cur_pos > max_dist) cur_pos - max_dist else 1;

            const b0: u32 = buf[cur_off];
            const b1: u32 = buf[cur_off + 1];
            const b2: u32 = buf[cur_off + 2];
            const b3: u32 = buf[cur_off + 3];

            const temp = CrcTable[b0] ^ b1;
            const h2: usize = temp & (kHash2Size - 1);
            const h3: usize = (temp ^ (b2 << 8)) & (kHash3Size - 1);
            const h4: usize = (temp ^ (b2 << 8) ^ (CrcTable[b3] << 5)) & (kHash4Size - 1);

            var cur_match = self.hash4[h4];
            self.hash2[h2] = cur_pos;
            self.hash3[h3] = cur_pos;
            self.hash4[h4] = cur_pos;

            var ptr1: usize = self.cyclic_pos * 2;
            var ptr0: usize = self.cyclic_pos * 2 + 1;
            var len0: u32 = 0;
            var len1: u32 = 0;
            var depth: u32 = kCutValue >> 1;

            while (true) {
                if (cur_match < pos_limit or cur_match >= cur_pos or depth == 0) {
                    self.son[ptr0] = 0;
                    self.son[ptr1] = 0;
                    break;
                }
                depth -= 1;
                self.total_tree_steps += 1;

                const delta: u32 = cur_pos - cur_match;
                const cyclic_match: usize = (self.cyclic_pos +% kDictSize -% @as(usize, delta)) & kDictMask;
                const pair_idx: usize = cyclic_match * 2;
                const ref_off: usize = cur_off - @as(usize, delta);

                var len: u32 = @min(len0, len1);
                if (buf[ref_off + len] == buf[cur_off + len]) {
                    len += 1;
                    while (len < len_limit and buf[ref_off + len] == buf[cur_off + len]) : (len += 1) {}
                    if (len == len_limit) {
                        self.son[ptr1] = self.son[pair_idx];
                        self.son[ptr0] = self.son[pair_idx + 1];
                        break;
                    }
                }

                if (buf[ref_off + len] < buf[cur_off + len]) {
                    self.son[ptr1] = cur_match;
                    ptr1 = pair_idx + 1;
                    cur_match = self.son[ptr1];
                    len1 = len;
                } else {
                    self.son[ptr0] = cur_match;
                    ptr0 = pair_idx;
                    cur_match = self.son[ptr0];
                    len0 = len;
                }
            }

            self.advancePos();
        }
    }

    inline fn advancePos(self: *Bt4MatchFinder) void {
        self.pos += 1;
        self.cyclic_pos = (self.cyclic_pos + 1) & kDictMask;
        if (self.history_len < kDictSize - 1) {
            self.history_len += 1;
        }
    }
};
