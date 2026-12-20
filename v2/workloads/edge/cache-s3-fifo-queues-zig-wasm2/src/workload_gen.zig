const std = @import("std");
const s3 = @import("s3fifo.zig");

// Baseline plain FIFO for verifying S3-FIFO scan-resistance advantage
pub const PlainFifo = struct {
    ring: []u64,
    head: usize,
    tail: usize,
    len: usize,
    cap: usize,
    hits: u32,
    misses: u32,

    pub fn init(alloc: std.mem.Allocator, cap: usize) !PlainFifo {
        return PlainFifo{
            .ring = try alloc.alloc(u64, cap),
            .head = 0,
            .tail = 0,
            .len = 0,
            .cap = cap,
            .hits = 0,
            .misses = 0,
        };
    }

    pub fn access(self: *PlainFifo, key: u64) void {
        var i: usize = 0;
        while (i < self.len) : (i += 1) {
            const pos = (self.head + i) % self.cap;
            if (self.ring[pos] == key) {
                self.hits += 1;
                return;
            }
        }
        self.misses += 1;
        if (self.len == self.cap) {
            self.head = (self.head + 1) % self.cap;
            self.len -= 1;
        }
        self.ring[self.tail] = key;
        self.tail = (self.tail + 1) % self.cap;
        self.len += 1;
    }
};

pub fn runScanResistanceTrace(alloc: std.mem.Allocator, cap: usize) !struct {
    s3_hits: u32,
    fifo_hits: u32,
    checksum: u64,
} {
    var cache = try s3.S3FifoCache.init(alloc, cap);
    var plain = try PlainFifo.init(alloc, cap);

    var hasher = std.hash.Fnv1a_64.init();
    var rng: u64 = 0xD1B54A32D192ED03;

    // 16,384 requests combining a hot working set (140 keys), warm set (450 keys),
    // and periodic full-table sequential scans (600 unique one-hit wonders per burst).
    var step: u32 = 0;
    while (step < 16384) : (step += 1) {
        rng = rng *% 6364136223846793005 +% 1442695040888963407;

        var key: u64 = undefined;
        const phase = step & 2047;
        if (phase >= 1200 and phase < 1800) {
            // Sequential scan of one-hit wonders
            key = 100000 +% @as(u64, step);
        } else {
            const r = (rng >> 32) % 100;
            if (r < 72) {
                key = 1 + ((rng >> 40) % 140);
            } else if (r < 92) {
                key = 141 + ((rng >> 40) % 450);
            } else {
                key = 1000 + ((rng >> 40) % 4000);
            }
        }

        if (cache.get(key)) |v| {
            var buf: [8]u8 = undefined;
            std.mem.writeInt(u64, &buf, v, .little);
            hasher.update(&buf);
        } else {
            const val = (key ^ @as(u64, step)) *% 0x9E3779B97F4A7C15;
            cache.put(key, val);
        }

        plain.access(key);
    }

    if (!cache.verifyIntegrity()) return error.IntegrityFailure;

    const stats = [_]u32{
        cache.hits_count,
        cache.misses_count,
        cache.promotions_to_main,
        cache.ghost_rescues,
        cache.small_evictions,
        cache.main_evictions,
        cache.main_second_chances,
        plain.hits,
    };
    for (stats) |st| {
        var buf: [4]u8 = undefined;
        std.mem.writeInt(u32, &buf, st, .little);
        hasher.update(&buf);
    }

    return .{
        .s3_hits = cache.hits_count,
        .fifo_hits = plain.hits,
        .checksum = hasher.final(),
    };
}
