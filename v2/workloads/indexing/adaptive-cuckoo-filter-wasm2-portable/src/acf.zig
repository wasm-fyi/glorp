const std = @import("std");

pub const NUM_BUCKETS: usize = 2048;
pub const SLOTS: usize = 4;
pub const MAX_KICKS: usize = 512;
pub const FP_MASK: u16 = 0x0FFF; // 12-bit fingerprints (0 reserved for empty)

const FP_SEEDS = [4]u64{
    0x9E37_79B9_7F4A_7C15,
    0xBF58_476D_1CE4_E5B9,
    0x94D0_49BB_1331_11EB,
    0xD6E8_FEB8_6659_FD93,
};

fn hashKey64(key: u64, seed: u64) u64 {
    const bytes = std.mem.asBytes(&key);
    return std.hash.Wyhash.hash(seed, bytes);
}

fn bucketIdx(key: u64, table: usize) usize {
    const seed: u64 = if (table == 0) 0x1111_2222_3333_4444 else 0xAAAA_BBBB_CCCC_DDDD;
    const h = hashKey64(key, seed);
    return @intCast(h & (NUM_BUCKETS - 1));
}

fn fingerprint(key: u64, sel: u8) u16 {
    const h = std.hash.XxHash64.hash(FP_SEEDS[sel & 3], std.mem.asBytes(&key));
    const fp: u16 = @intCast(h & FP_MASK);
    return if (fp == 0) 1 else fp;
}

pub const QueryResult = enum {
    negative,
    true_positive,
    false_positive_adapted,
};

pub const AdaptiveCuckooFilter = struct {
    // Compact filter: 2 tables x NUM_BUCKETS x 4 slots (12-bit FP; 0 = empty)
    fps: [2][NUM_BUCKETS][SLOTS]u16,
    // Bucket-level hash selector in 0..3
    sels: [2][NUM_BUCKETS]u8,
    // Synchronized backing main cuckoo hash table storing exact keys (0 = empty)
    keys: [2][NUM_BUCKETS][SLOTS]u64,

    count: usize,
    kicks: u64,
    swaps: u64,
    rng: u64,

    pub fn init(self: *AdaptiveCuckooFilter) void {
        @memset(std.mem.asBytes(&self.fps), 0);
        @memset(std.mem.asBytes(&self.sels), 0);
        @memset(std.mem.asBytes(&self.keys), 0);
        self.count = 0;
        self.kicks = 0;
        self.swaps = 0;
        self.rng = 0x2026_1218_ACF0_0001;
    }

    fn nextRng(self: *AdaptiveCuckooFilter) u64 {
        self.rng +%= 0x9E37_79B9_7F4A_7C15;
        var z = self.rng;
        z = (z ^ (z >> 30)) *% 0xBF58_476D_1CE4_E5B9;
        z = (z ^ (z >> 27)) *% 0x94D0_49BB_1331_11EB;
        return z ^ (z >> 31);
    }

    fn simdBucketMatch(bucket: *const [SLOTS]u16, fp: u16) bool {
        const v_bucket: @Vector(4, u16) = bucket.*;
        const v_fp: @Vector(4, u16) = @splat(fp);
        return @reduce(.Or, v_bucket == v_fp);
    }

    fn adaptBucket(self: *AdaptiveCuckooFilter, t: usize, b: usize, query_key: u64) void {
        // Rotate hash selector until query_key no longer collides in this bucket (up to 3 tries)
        var tries: usize = 0;
        while (tries < 3) : (tries += 1) {
            const new_sel = (self.sels[t][b] + 1) & 3;
            self.sels[t][b] = new_sel;
            self.swaps += 1;

            const qfp = fingerprint(query_key, new_sel);
            var collision = false;
            for (0..SLOTS) |s| {
                const k = self.keys[t][b][s];
                if (k != 0) {
                    const nfp = fingerprint(k, new_sel);
                    self.fps[t][b][s] = nfp;
                    if (nfp == qfp) collision = true;
                } else {
                    self.fps[t][b][s] = 0;
                }
            }
            if (!collision) break;
        }
    }

    pub fn insert(self: *AdaptiveCuckooFilter, key: u64) bool {
        if (key == 0) return false;
        const b0 = bucketIdx(key, 0);
        const b1 = bucketIdx(key, 1);

        // Check duplicate or empty slot in bucket 0
        for (0..SLOTS) |s| {
            if (self.keys[0][b0][s] == key) return true;
        }
        for (0..SLOTS) |s| {
            if (self.keys[1][b1][s] == key) return true;
        }

        for (0..SLOTS) |s| {
            if (self.keys[0][b0][s] == 0) {
                self.keys[0][b0][s] = key;
                self.fps[0][b0][s] = fingerprint(key, self.sels[0][b0]);
                self.count += 1;
                return true;
            }
        }
        for (0..SLOTS) |s| {
            if (self.keys[1][b1][s] == 0) {
                self.keys[1][b1][s] = key;
                self.fps[1][b1][s] = fingerprint(key, self.sels[1][b1]);
                self.count += 1;
                return true;
            }
        }

        // Cuckoo eviction loop alternating between table 0 and table 1
        var cur_t: usize = @intCast(self.nextRng() & 1);
        var cur_key = key;
        var cur_b = if (cur_t == 0) b0 else b1;

        var step: usize = 0;
        while (step < MAX_KICKS) : (step += 1) {
            const victim_slot: usize = @intCast(self.nextRng() & (SLOTS - 1));
            const victim_key = self.keys[cur_t][cur_b][victim_slot];
            self.keys[cur_t][cur_b][victim_slot] = cur_key;
            self.fps[cur_t][cur_b][victim_slot] = fingerprint(cur_key, self.sels[cur_t][cur_b]);
            self.kicks += 1;

            cur_key = victim_key;
            cur_t = 1 - cur_t;
            cur_b = bucketIdx(cur_key, cur_t);

            for (0..SLOTS) |s| {
                if (self.keys[cur_t][cur_b][s] == 0) {
                    self.keys[cur_t][cur_b][s] = cur_key;
                    self.fps[cur_t][cur_b][s] = fingerprint(cur_key, self.sels[cur_t][cur_b]);
                    self.count += 1;
                    return true;
                }
            }
        }
        return false;
    }

    pub fn remove(self: *AdaptiveCuckooFilter, key: u64) bool {
        const b0 = bucketIdx(key, 0);
        for (0..SLOTS) |s| {
            if (self.keys[0][b0][s] == key) {
                self.keys[0][b0][s] = 0;
                self.fps[0][b0][s] = 0;
                self.count -= 1;
                return true;
            }
        }
        const b1 = bucketIdx(key, 1);
        for (0..SLOTS) |s| {
            if (self.keys[1][b1][s] == key) {
                self.keys[1][b1][s] = 0;
                self.fps[1][b1][s] = 0;
                self.count -= 1;
                return true;
            }
        }
        return false;
    }

    pub fn queryAndAdapt(self: *AdaptiveCuckooFilter, key: u64) QueryResult {
        const b0 = bucketIdx(key, 0);
        const fp0 = fingerprint(key, self.sels[0][b0]);
        const hit0 = simdBucketMatch(&self.fps[0][b0], fp0);

        const b1 = bucketIdx(key, 1);
        const fp1 = fingerprint(key, self.sels[1][b1]);
        const hit1 = simdBucketMatch(&self.fps[1][b1], fp1);

        if (!hit0 and !hit1) {
            return .negative;
        }

        // Fast filter matched: verify against backing cuckoo hash table
        if (hit0) {
            for (0..SLOTS) |s| {
                if (self.keys[0][b0][s] == key) return .true_positive;
            }
        }
        if (hit1) {
            for (0..SLOTS) |s| {
                if (self.keys[1][b1][s] == key) return .true_positive;
            }
        }

        // False positive detected! Swap hash seeds on matching bucket(s)
        if (hit0) self.adaptBucket(0, b0, key);
        if (hit1) self.adaptBucket(1, b1, key);
        return .false_positive_adapted;
    }
};
