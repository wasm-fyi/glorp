//! DuckDB-style Columnar RowGroup Storage, Column Compression Codecs
//! (FOR + Bit-Packing, Dictionary + RLE, Delta + ZigZag Varint), Zone Maps,
//! Deletion Bitmasks, and SIMD Vectorized OLAP Execution Engine.

const std = @import("std");

pub const ROWGROUP_CAP: usize = 1024;
pub const MAX_ROWGROUPS: usize = 8; // Up to 8,192 rows across 8 RowGroups
pub const MAX_ROWS: usize = ROWGROUP_CAP * MAX_ROWGROUPS;
pub const BITMAP_WORDS: usize = ROWGROUP_CAP / 64;
pub const NUM_REGIONS: usize = 8;
pub const NUM_CATEGORIES: usize = 16;
pub const NUM_GROUPS: usize = NUM_REGIONS * NUM_CATEGORIES; // 128 groups

pub const Row = struct {
    pk: u64,
    cust_id: i32,
    category: u16,
    amount: i64,
    region: u8,
};

pub const ZoneMap = struct {
    min_pk: u64,
    max_pk: u64,
    min_cust: i32,
    max_cust: i32,
    min_amount: i64,
    max_amount: i64,
    live_rows: u32,
    dirty: bool,

    pub fn initEmpty() ZoneMap {
        return .{
            .min_pk = std.math.maxInt(u64),
            .max_pk = 0,
            .min_cust = std.math.maxInt(i32),
            .max_cust = std.math.minInt(i32),
            .min_amount = std.math.maxInt(i64),
            .max_amount = std.math.minInt(i64),
            .live_rows = 0,
            .dirty = false,
        };
    }

    pub fn observe(self: *ZoneMap, r: Row) void {
        if (r.pk < self.min_pk) self.min_pk = r.pk;
        if (r.pk > self.max_pk) self.max_pk = r.pk;
        if (r.cust_id < self.min_cust) self.min_cust = r.cust_id;
        if (r.cust_id > self.max_cust) self.max_cust = r.cust_id;
        if (r.amount < self.min_amount) self.min_amount = r.amount;
        if (r.amount > self.max_amount) self.max_amount = r.amount;
    }
};

/// Compressed byte segments for a single RowGroup.
pub const CompressedSegment = struct {
    // FOR + Bit-Packed cust_id
    for_base: i32,
    for_bit_width: u8,
    for_bytes_len: u32,
    for_buf: [ROWGROUP_CAP * 4]u8,

    // Dictionary + RLE category
    dict_len: u16,
    dict: [NUM_CATEGORIES]u16,
    rle_runs: u32,
    rle_vals: [ROWGROUP_CAP]u8,
    rle_counts: [ROWGROUP_CAP]u16,

    // Delta + ZigZag Varint amount
    delta_first: i64,
    delta_bytes_len: u32,
    delta_buf: [ROWGROUP_CAP * 10]u8,

    // 4-bit packed region (2 rows per byte)
    region_bytes_len: u32,
    region_buf: [ROWGROUP_CAP / 2]u8,

    pub fn totalBytes(self: *const CompressedSegment) usize {
        return self.for_bytes_len +
            @as(usize, self.dict_len) * 2 +
            @as(usize, self.rle_runs) * 3 +
            self.delta_bytes_len +
            self.region_bytes_len;
    }
};

pub const RowGroup = struct {
    count: u32,
    zmap: ZoneMap,
    // 1 bit = row is visible/live; 0 bit = deleted or uncommitted
    live_mask: [BITMAP_WORDS]u64,

    // Uncompressed active columnar slabs (16-byte aligned for SIMD128)
    pk: [ROWGROUP_CAP]u64 align(16),
    cust_id: [ROWGROUP_CAP]i32 align(16),
    category: [ROWGROUP_CAP]u16 align(16),
    amount: [ROWGROUP_CAP]i64 align(16),
    region: [ROWGROUP_CAP]u8 align(16),

    compressed: CompressedSegment,
    has_compressed: bool,

    pub fn reset(self: *RowGroup) void {
        self.count = 0;
        self.zmap = ZoneMap.initEmpty();
        @memset(&self.live_mask, 0);
        self.has_compressed = false;
    }

    pub inline fn isLive(self: *const RowGroup, local_row: usize) bool {
        const w = local_row >> 6;
        const b: u6 = @intCast(local_row & 63);
        return ((self.live_mask[w] >> b) & 1) != 0;
    }

    pub inline fn setLive(self: *RowGroup, local_row: usize, live: bool) void {
        const w = local_row >> 6;
        const b: u6 = @intCast(local_row & 63);
        const mask = @as(u64, 1) << b;
        const was = (self.live_mask[w] & mask) != 0;
        if (live and !was) {
            self.live_mask[w] |= mask;
            self.zmap.live_rows += 1;
        } else if (!live and was) {
            self.live_mask[w] &= ~mask;
            self.zmap.live_rows -= 1;
        }
    }

    pub fn rebuildZoneMap(self: *RowGroup) void {
        var zm = ZoneMap.initEmpty();
        for (0..self.count) |i| {
            if (!self.isLive(i)) continue;
            zm.live_rows += 1;
            zm.observe(.{
                .pk = self.pk[i],
                .cust_id = self.cust_id[i],
                .category = self.category[i],
                .amount = self.amount[i],
                .region = self.region[i],
            });
        }
        self.zmap = zm;
    }

    /// Compress all columns of this RowGroup into compact columnar encodings.
    pub fn compress(self: *RowGroup) usize {
        const n: usize = self.count;
        if (n == 0) return 0;

        // 1. Frame-of-Reference + Bit-Packing for cust_id
        var min_c: i32 = self.cust_id[0];
        var max_c: i32 = self.cust_id[0];
        for (1..n) |i| {
            if (self.cust_id[i] < min_c) min_c = self.cust_id[i];
            if (self.cust_id[i] > max_c) max_c = self.cust_id[i];
        }
        const span: u32 = @intCast(@as(i64, max_c) - @as(i64, min_c));
        const bw: u8 = if (span == 0) 1 else @intCast(32 - @clz(span));
        self.compressed.for_base = min_c;
        self.compressed.for_bit_width = bw;

        var bit_buf: u64 = 0;
        var bit_cnt: u6 = 0;
        var out_pos: usize = 0;
        for (0..n) |i| {
            const delta: u32 = @intCast(@as(i64, self.cust_id[i]) - @as(i64, min_c));
            bit_buf |= @as(u64, delta) << bit_cnt;
            bit_cnt += @intCast(bw);
            while (bit_cnt >= 8) {
                self.compressed.for_buf[out_pos] = @truncate(bit_buf);
                out_pos += 1;
                bit_buf >>= 8;
                bit_cnt -= 8;
            }
        }
        if (bit_cnt > 0) {
            self.compressed.for_buf[out_pos] = @truncate(bit_buf);
            out_pos += 1;
        }
        self.compressed.for_bytes_len = @intCast(out_pos);

        // 2. Dictionary + RLE for category
        var dict_len: u16 = 0;
        var runs: u32 = 0;
        for (0..n) |i| {
            const cat = self.category[i];
            var code: u8 = 0;
            var found = false;
            for (0..dict_len) |d| {
                if (self.compressed.dict[d] == cat) {
                    code = @intCast(d);
                    found = true;
                    break;
                }
            }
            if (!found) {
                code = @intCast(dict_len);
                self.compressed.dict[dict_len] = cat;
                dict_len += 1;
            }
            if (runs > 0 and self.compressed.rle_vals[runs - 1] == code and self.compressed.rle_counts[runs - 1] < 65535) {
                self.compressed.rle_counts[runs - 1] += 1;
            } else {
                self.compressed.rle_vals[runs] = code;
                self.compressed.rle_counts[runs] = 1;
                runs += 1;
            }
        }
        self.compressed.dict_len = dict_len;
        self.compressed.rle_runs = runs;

        // 3. Delta + ZigZag + LEB128 Varint for amount
        self.compressed.delta_first = self.amount[0];
        var dpos: usize = 0;
        var prev: i64 = self.amount[0];
        for (1..n) |i| {
            const diff: i64 = self.amount[i] -% prev;
            prev = self.amount[i];
            const zz: u64 = @bitCast((diff << 1) ^ (diff >> 63));
            var v = zz;
            while (v >= 0x80) {
                self.compressed.delta_buf[dpos] = @as(u8, @truncate(v)) | 0x80;
                dpos += 1;
                v >>= 7;
            }
            self.compressed.delta_buf[dpos] = @truncate(v);
            dpos += 1;
        }
        self.compressed.delta_bytes_len = @intCast(dpos);

        // 4. 4-bit Nibble Packing for region
        const rbytes = (n + 1) >> 1;
        for (0..rbytes) |b| {
            const lo = self.region[2 * b] & 0x0F;
            const hi = if (2 * b + 1 < n) (self.region[2 * b + 1] & 0x0F) else 0;
            self.compressed.region_buf[b] = lo | (hi << 4);
        }
        self.compressed.region_bytes_len = @intCast(rbytes);

        self.has_compressed = true;
        return self.compressed.totalBytes();
    }

    /// Decompress all encoded column segments and assert 100% lossless bit-for-bit equality.
    pub fn verifyDecompression(self: *const RowGroup) u64 {
        const n: usize = self.count;
        if (n == 0 or !self.has_compressed) return 0;

        var h: u64 = 0xcbf29ce484222325;

        // 1. Verify FOR + Bit-Packed cust_id
        const bw: u6 = @intCast(self.compressed.for_bit_width);
        const mask: u64 = (@as(u64, 1) << bw) - 1;
        var bit_buf: u64 = 0;
        var bit_cnt: u6 = 0;
        var in_pos: usize = 0;
        for (0..n) |i| {
            while (bit_cnt < bw) {
                bit_buf |= @as(u64, self.compressed.for_buf[in_pos]) << bit_cnt;
                in_pos += 1;
                bit_cnt += 8;
            }
            const delta: u32 = @truncate(bit_buf & mask);
            bit_buf >>= bw;
            bit_cnt -= bw;
            const decoded: i32 = @intCast(@as(i64, self.compressed.for_base) + @as(i64, delta));
            if (decoded != self.cust_id[i]) unreachable;
            h = (h ^ @as(u64, @bitCast(@as(i64, decoded)))) *% 0x100000001b3;
        }

        // 2. Verify Dictionary + RLE category
        var row_idx: usize = 0;
        for (0..self.compressed.rle_runs) |r| {
            const cat = self.compressed.dict[self.compressed.rle_vals[r]];
            const cnt = self.compressed.rle_counts[r];
            for (0..cnt) |_| {
                if (cat != self.category[row_idx]) unreachable;
                row_idx += 1;
            }
        }
        if (row_idx != n) unreachable;

        // 3. Verify Delta + ZigZag Varint amount
        var acc_amt: i64 = self.compressed.delta_first;
        if (acc_amt != self.amount[0]) unreachable;
        var dpos: usize = 0;
        for (1..n) |i| {
            var zz: u64 = 0;
            var shift: u6 = 0;
            while (true) {
                const byte = self.compressed.delta_buf[dpos];
                dpos += 1;
                zz |= @as(u64, byte & 0x7F) << shift;
                if ((byte & 0x80) == 0) break;
                shift += 7;
            }
            const diff: i64 = @bitCast((zz >> 1) ^ (~(zz & 1) +% 1));
            acc_amt +%= diff;
            if (acc_amt != self.amount[i]) unreachable;
            h = (h ^ @as(u64, @bitCast(acc_amt))) *% 0x100000001b3;
        }

        // 4. Verify 4-bit Nibble Packed region
        for (0..n) |i| {
            const packed_b = self.compressed.region_buf[i >> 1];
            const dec_r: u8 = if ((i & 1) == 0) (packed_b & 0x0F) else (packed_b >> 4);
            if (dec_r != self.region[i]) unreachable;
        }

        return h;
    }
};

pub const GroupAgg = struct {
    count: u64,
    sum_amount: i64,
    min_amount: i64,
    max_amount: i64,
};

pub const QueryFilter = struct {
    min_cust: i32,
    max_cust: i32,
    min_amount: i64,
    region_mask: u8, // bitmask over regions 0..7
};

pub const QueryResult = struct {
    rowgroups_skipped: u32,
    rowgroups_scanned: u32,
    matched_rows: u64,
    groups: [NUM_GROUPS]GroupAgg,
};

pub const ColumnarTable = struct {
    num_rowgroups: u32,
    rowgroups: [MAX_ROWGROUPS]RowGroup,
    sel_vec: [ROWGROUP_CAP]u16, // reusable selection vector

    pub fn reset(self: *ColumnarTable) void {
        self.num_rowgroups = 0;
        for (0..MAX_ROWGROUPS) |i| {
            self.rowgroups[i].reset();
        }
    }

    pub fn appendRow(self: *ColumnarTable, r: Row) u32 {
        if (self.num_rowgroups == 0 or self.rowgroups[self.num_rowgroups - 1].count >= ROWGROUP_CAP) {
            if (self.num_rowgroups >= MAX_ROWGROUPS) unreachable;
            self.rowgroups[self.num_rowgroups].reset();
            self.num_rowgroups += 1;
        }
        const rg_idx = self.num_rowgroups - 1;
        const rg = &self.rowgroups[rg_idx];
        const local_idx = rg.count;
        rg.pk[local_idx] = r.pk;
        rg.cust_id[local_idx] = r.cust_id;
        rg.category[local_idx] = r.category;
        rg.amount[local_idx] = r.amount;
        rg.region[local_idx] = r.region;
        rg.count += 1;
        rg.setLive(local_idx, true);
        rg.zmap.observe(r);
        rg.has_compressed = false;
        return rg_idx * @as(u32, ROWGROUP_CAP) + local_idx;
    }

    pub fn getRow(self: *const ColumnarTable, row_id: u32) Row {
        const rg_idx = row_id / @as(u32, ROWGROUP_CAP);
        const local_idx = row_id % @as(u32, ROWGROUP_CAP);
        const rg = &self.rowgroups[rg_idx];
        return .{
            .pk = rg.pk[local_idx],
            .cust_id = rg.cust_id[local_idx],
            .category = rg.category[local_idx],
            .amount = rg.amount[local_idx],
            .region = rg.region[local_idx],
        };
    }

    pub fn isRowLive(self: *const ColumnarTable, row_id: u32) bool {
        const rg_idx = row_id / @as(u32, ROWGROUP_CAP);
        const local_idx = row_id % @as(u32, ROWGROUP_CAP);
        return self.rowgroups[rg_idx].isLive(local_idx);
    }

    pub fn updateRow(self: *ColumnarTable, row_id: u32, r: Row) void {
        const rg_idx = row_id / @as(u32, ROWGROUP_CAP);
        const local_idx = row_id % @as(u32, ROWGROUP_CAP);
        const rg = &self.rowgroups[rg_idx];
        rg.pk[local_idx] = r.pk;
        rg.cust_id[local_idx] = r.cust_id;
        rg.category[local_idx] = r.category;
        rg.amount[local_idx] = r.amount;
        rg.region[local_idx] = r.region;
        rg.zmap.observe(r);
        rg.zmap.dirty = true;
        rg.has_compressed = false;
    }

    pub fn setRowLive(self: *ColumnarTable, row_id: u32, live: bool) void {
        const rg_idx = row_id / @as(u32, ROWGROUP_CAP);
        const local_idx = row_id % @as(u32, ROWGROUP_CAP);
        const rg = &self.rowgroups[rg_idx];
        rg.setLive(local_idx, live);
        rg.zmap.dirty = true;
        rg.has_compressed = false;
    }

    pub fn refreshAllZoneMaps(self: *ColumnarTable) void {
        for (0..self.num_rowgroups) |i| {
            if (self.rowgroups[i].zmap.dirty) {
                self.rowgroups[i].rebuildZoneMap();
            }
        }
    }

    /// Vectorized SIMD OLAP execution: Zone Map pruning -> SIMD128 predicate
    /// selection vector generation -> GROUP BY (region, category) aggregation.
    pub fn executeVectorizedQuery(self: *ColumnarTable, filter: QueryFilter, out: *QueryResult) void {
        out.rowgroups_skipped = 0;
        out.rowgroups_scanned = 0;
        out.matched_rows = 0;
        for (0..NUM_GROUPS) |g| {
            out.groups[g] = .{
                .count = 0,
                .sum_amount = 0,
                .min_amount = std.math.maxInt(i64),
                .max_amount = std.math.minInt(i64),
            };
        }

        const v_min_cust: @Vector(4, i32) = @splat(filter.min_cust);
        const v_max_cust: @Vector(4, i32) = @splat(filter.max_cust);
        const v_min_amt: @Vector(2, i64) = @splat(filter.min_amount);

        for (0..self.num_rowgroups) |rg_idx| {
            const rg = &self.rowgroups[rg_idx];
            if (rg.zmap.live_rows == 0) {
                out.rowgroups_skipped += 1;
                continue;
            }
            // Zone Map pruning!
            if (rg.zmap.max_cust < filter.min_cust or
                rg.zmap.min_cust > filter.max_cust or
                rg.zmap.max_amount < filter.min_amount)
            {
                out.rowgroups_skipped += 1;
                continue;
            }

            out.rowgroups_scanned += 1;
            var sel_len: usize = 0;
            const n: usize = rg.count;

            // Stage 1: Vectorized SIMD128 predicate filter in 4-wide chunks -> selection vector
            var i: usize = 0;
            while (i + 4 <= n) : (i += 4) {
                const cvec: @Vector(4, i32) = rg.cust_id[i..][0..4].*;
                const c_ok = (cvec >= v_min_cust) & (cvec <= v_max_cust);
                const c_mask: u4 = @bitCast(c_ok);
                if (c_mask == 0) continue;

                const a0: @Vector(2, i64) = rg.amount[i..][0..2].*;
                const a1: @Vector(2, i64) = rg.amount[i + 2 ..][0..2].*;
                const a0_mask: u2 = @bitCast(a0 >= v_min_amt);
                const a1_mask: u2 = @bitCast(a1 >= v_min_amt);
                const a_mask: u4 = @as(u4, a0_mask) | (@as(u4, a1_mask) << 2);

                var combined = c_mask & a_mask;
                while (combined != 0) {
                    const lane: usize = @ctz(combined);
                    combined &= combined - 1;
                    const row_pos = i + lane;
                    if (rg.isLive(row_pos)) {
                        const rbit = @as(u8, 1) << @as(u3, @intCast(rg.region[row_pos] & 7));
                        if ((filter.region_mask & rbit) != 0) {
                            self.sel_vec[sel_len] = @intCast(row_pos);
                            sel_len += 1;
                        }
                    }
                }
            }
            while (i < n) : (i += 1) {
                if (rg.isLive(i) and
                    rg.cust_id[i] >= filter.min_cust and
                    rg.cust_id[i] <= filter.max_cust and
                    rg.amount[i] >= filter.min_amount)
                {
                    const rbit = @as(u8, 1) << @as(u3, @intCast(rg.region[i] & 7));
                    if ((filter.region_mask & rbit) != 0) {
                        self.sel_vec[sel_len] = @intCast(i);
                        sel_len += 1;
                    }
                }
            }

            // Stage 2: Tight scatter aggregation over selection vector
            out.matched_rows += sel_len;
            for (0..sel_len) |s| {
                const pos = self.sel_vec[s];
                const gid = (@as(usize, rg.region[pos] & 7) << 4) | @as(usize, rg.category[pos] & 15);
                const amt = rg.amount[pos];
                var g = &out.groups[gid];
                g.count += 1;
                g.sum_amount +%= amt;
                if (amt < g.min_amount) g.min_amount = amt;
                if (amt > g.max_amount) g.max_amount = amt;
            }
        }
    }
};
