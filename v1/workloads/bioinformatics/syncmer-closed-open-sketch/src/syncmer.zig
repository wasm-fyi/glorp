const std = @import("std");

pub const SyncmerKind = enum {
    closed,
    open,
};

pub const SyncmerHit = struct {
    kmer_hash: u64,
    pos: u32,
    strand: u8,
};

const RingEntry = struct {
    smer_hash: u64,
    pos: usize,
};

/// Power-of-2 monotonic deque ring buffer tracking sliding s-mer minimum.
const RING_CAP: usize = 64;
const RING_MASK: usize = RING_CAP - 1;

const MonotonicRing = struct {
    buf: [RING_CAP]RingEntry = undefined,
    head: usize = 0,
    tail: usize = 0,

    fn reset(self: *MonotonicRing) void {
        self.head = 0;
        self.tail = 0;
    }

    fn count(self: *const MonotonicRing) usize {
        return self.tail -% self.head;
    }

    fn push(self: *MonotonicRing, smer_hash: u64, pos: usize, win_start: usize) void {
        while (self.count() > 0) {
            const front = self.buf[self.head & RING_MASK];
            if (front.pos < win_start) {
                self.head +%= 1;
            } else {
                break;
            }
        }
        while (self.count() > 0) {
            const back_idx = (self.tail -% 1) & RING_MASK;
            const back = self.buf[back_idx];
            if (back.smer_hash > smer_hash) {
                self.tail -%= 1;
            } else {
                break;
            }
        }
        self.buf[self.tail & RING_MASK] = .{ .smer_hash = smer_hash, .pos = pos };
        self.tail +%= 1;
    }

    fn minPos(self: *const MonotonicRing) usize {
        return self.buf[self.head & RING_MASK].pos;
    }
};

pub fn mix64(x_in: u64) u64 {
    var z = x_in +% 0x9E3779B97F4A7C15;
    z = (z ^ (z >> 30)) *% 0xBF58476D1CE4E5B9;
    z = (z ^ (z >> 27)) *% 0x94D049BB133111EB;
    return z ^ (z >> 31);
}

inline fn baseCode(ch: u8) u64 {
    return switch (ch) {
        'A' => 0,
        'C' => 1,
        'G' => 2,
        'T' => 3,
        else => 0,
    };
}

/// Extract closed (pos 0 or k-s) or open (pos t) (k, s)-syncmers using an O(1)-amortized
/// sliding s-mer minimum window ring buffer over canonical 2-bit k-mers and s-mers.
pub fn extractSyncmers(
    seq: []const u8,
    k: usize,
    s: usize,
    kind: SyncmerKind,
    open_offset: usize,
    out: *std.ArrayListUnmanaged(SyncmerHit),
    alloc: std.mem.Allocator,
) !void {
    if (seq.len < k or s >= k) return;
    const w: usize = k - s + 1;
    if (w >= RING_CAP) return;

    const k_mask: u64 = (@as(u64, 1) << @intCast(2 * k)) - 1;
    const s_mask: u64 = (@as(u64, 1) << @intCast(2 * s)) - 1;
    const k_rev_shift: u6 = @intCast(2 * (k - 1));
    const s_rev_shift: u6 = @intCast(2 * (s - 1));

    var ring = MonotonicRing{};
    ring.reset();

    var k_fwd: u64 = 0;
    var k_rev: u64 = 0;
    var s_fwd: u64 = 0;
    var s_rev: u64 = 0;

    for (seq, 0..) |ch, i| {
        const b = baseCode(ch);
        const bc = 3 - b;

        k_fwd = ((k_fwd << 2) | b) & k_mask;
        k_rev = (k_rev >> 2) | (bc << k_rev_shift);

        s_fwd = ((s_fwd << 2) | b) & s_mask;
        s_rev = (s_rev >> 2) | (bc << s_rev_shift);

        if (i + 1 >= s) {
            const smer_pos = i + 1 - s;
            const s_canon = @min(s_fwd, s_rev);
            const s_hash = mix64(s_canon ^ 0x517CC1B727220A95);
            const win_start = if (i + 1 >= k) (i + 1 - k) else 0;
            ring.push(s_hash, smer_pos, win_start);
        }

        if (i + 1 >= k) {
            const kmer_pos = i + 1 - k;
            const min_s_pos = ring.minPos();
            const rel_pos = min_s_pos - kmer_pos;
            const selected = switch (kind) {
                .closed => (rel_pos == 0 or rel_pos == k - s),
                .open => (rel_pos == open_offset),
            };
            if (selected) {
                const k_canon = @min(k_fwd, k_rev);
                const kh = mix64(k_canon ^ 0xA0761D6478BD642F);
                const strand: u8 = if (k_fwd <= k_rev) 0 else 1;
                try out.append(alloc, .{
                    .kmer_hash = kh,
                    .pos = @intCast(kmer_pos),
                    .strand = strand,
                });
            }
        }
    }
}

/// Brute-force O(w) syncmer oracle used to verify ring-buffer correctness on test reads.
pub fn verifySyncmersBrute(
    seq: []const u8,
    k: usize,
    s: usize,
    kind: SyncmerKind,
    open_offset: usize,
    ring_hits: []const SyncmerHit,
) bool {
    if (seq.len < k) return ring_hits.len == 0;
    var idx: usize = 0;
    var i: usize = 0;
    while (i + k <= seq.len) : (i += 1) {
        var best_hash: u64 = std.math.maxInt(u64);
        var best_rel: usize = 0;
        var j: usize = 0;
        while (j <= k - s) : (j += 1) {
            var s_fwd: u64 = 0;
            var s_rev: u64 = 0;
            var p: usize = 0;
            while (p < s) : (p += 1) {
                const b = baseCode(seq[i + j + p]);
                s_fwd = (s_fwd << 2) | b;
                s_rev = (s_rev >> 2) | ((3 - b) << @intCast(2 * (s - 1)));
            }
            const sh = mix64(@min(s_fwd, s_rev) ^ 0x517CC1B727220A95);
            if (sh < best_hash) {
                best_hash = sh;
                best_rel = j;
            }
        }
        const selected = switch (kind) {
            .closed => (best_rel == 0 or best_rel == k - s),
            .open => (best_rel == open_offset),
        };
        if (selected) {
            if (idx >= ring_hits.len or ring_hits[idx].pos != @as(u32, @intCast(i))) {
                return false;
            }
            idx += 1;
        }
    }
    return idx == ring_hits.len;
}
