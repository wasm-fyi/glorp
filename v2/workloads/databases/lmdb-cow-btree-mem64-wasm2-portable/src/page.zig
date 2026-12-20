const std = @import("std");

pub const PAGE_SIZE: usize = 4096;
pub const MAX_KEY_LEN: usize = 48;
pub const MAX_VAL_LEN: usize = 160;
pub const NUM_DBS: usize = 3;
pub const INVALID_PGNO: u64 = 0xFFFF_FFFF_FFFF_FFFF;

pub const PageKind = enum(u16) {
    free = 0,
    meta = 1,
    branch = 2,
    leaf = 3,
};

pub const DbRoot = extern struct {
    root_pgno: u64,
    depth: u32,
    branch_pages: u32,
    leaf_pages: u32,
    entries: u32,

    pub fn empty() DbRoot {
        return .{
            .root_pgno = INVALID_PGNO,
            .depth = 0,
            .branch_pages = 0,
            .leaf_pages = 0,
            .entries = 0,
        };
    }
};

pub const META_MAGIC: u64 = 0x4C4D_4442_5736_3401; // "LMDBW64\x01"

pub const MetaPage = extern struct {
    magic: u64,
    txnid: u64,
    last_pgno: u64,
    reclaimed_total: u64,
    committed_txns: u64,
    aborted_txns: u64,
    dbs: [NUM_DBS]DbRoot,
    crc32: u32,
    _pad: u32,
    xxh64: u64,

    pub fn computeChecksums(self: *MetaPage) void {
        self.crc32 = 0;
        self.xxh64 = 0;
        const bytes = std.mem.asBytes(self);
        const payload = bytes[0 .. @offsetOf(MetaPage, "crc32")];
        self.crc32 = std.hash.Crc32.hash(payload);
        self.xxh64 = std.hash.XxHash64.hash(0x9E37_79B9_7F4A_7C15, payload);
    }

    pub fn verify(self: *const MetaPage) bool {
        if (self.magic != META_MAGIC) return false;
        const bytes = std.mem.asBytes(self);
        const payload = bytes[0 .. @offsetOf(MetaPage, "crc32")];
        const c = std.hash.Crc32.hash(payload);
        const x = std.hash.XxHash64.hash(0x9E37_79B9_7F4A_7C15, payload);
        return c == self.crc32 and x == self.xxh64;
    }
};

/// Slotted B+Tree page header (24 bytes) followed by array of SlotEntry (12 bytes each).
/// Data payloads grow downward from PAGE_SIZE toward lower.
pub const PageHeader = extern struct {
    pgno: u64,
    txnid: u64,
    kind: u16,
    num_keys: u16,
    upper: u16,
    crc32: u32,
    _pad: u16,
};

pub const HEADER_SIZE: usize = @sizeOf(PageHeader);

/// Compact 12-byte slot directory entry with an 8-byte big-endian key prefix
/// for SIMD-accelerated key narrowing before full byte comparison.
pub const SlotEntry = extern struct {
    prefix: u64,
    offset: u16,
    key_len: u8,
    val_len: u8,
};

pub const SLOT_SIZE: usize = @sizeOf(SlotEntry);

pub const RawPage = extern struct {
    bytes: [PAGE_SIZE]u8 align(16),

    pub inline fn header(self: *RawPage) *PageHeader {
        return @ptrCast(@alignCast(&self.bytes[0]));
    }

    pub inline fn headerConst(self: *const RawPage) *const PageHeader {
        return @ptrCast(@alignCast(&self.bytes[0]));
    }

    pub inline fn meta(self: *RawPage) *MetaPage {
        return @ptrCast(@alignCast(&self.bytes[0]));
    }

    pub inline fn metaConst(self: *const RawPage) *const MetaPage {
        return @ptrCast(@alignCast(&self.bytes[0]));
    }

    pub fn initSlotted(self: *RawPage, pgno: u64, txnid: u64, kind: PageKind) void {
        const h = self.header();
        h.pgno = pgno;
        h.txnid = txnid;
        h.kind = @intFromEnum(kind);
        h.num_keys = 0;
        h.upper = @intCast(PAGE_SIZE);
        h.crc32 = 0;
        h._pad = 0;
    }

    pub inline fn slots(self: *RawPage) [*]SlotEntry {
        return @ptrCast(@alignCast(&self.bytes[HEADER_SIZE]));
    }

    pub inline fn slotsConst(self: *const RawPage) [*]const SlotEntry {
        return @ptrCast(@alignCast(&self.bytes[HEADER_SIZE]));
    }

    pub inline fn lowerOffset(self: *const RawPage) usize {
        return HEADER_SIZE + @as(usize, self.headerConst().num_keys) * SLOT_SIZE;
    }

    pub inline fn freeSpace(self: *const RawPage) usize {
        const low = self.lowerOffset();
        const up: usize = self.headerConst().upper;
        return if (up > low) up - low else 0;
    }

    pub inline fn keyAt(self: *const RawPage, idx: usize) []const u8 {
        const s = self.slotsConst()[idx];
        const off: usize = s.offset;
        return self.bytes[off .. off + s.key_len];
    }

    pub inline fn leafValAt(self: *const RawPage, idx: usize) []const u8 {
        const s = self.slotsConst()[idx];
        const off: usize = s.offset + s.key_len;
        return self.bytes[off .. off + s.val_len];
    }

    pub inline fn branchChildAt(self: *const RawPage, idx: usize) u64 {
        const s = self.slotsConst()[idx];
        const off: usize = s.offset + s.key_len;
        return std.mem.readInt(u64, self.bytes[off..][0..8], .little);
    }

    pub inline fn setBranchChildAt(self: *RawPage, idx: usize, child: u64) void {
        const s = self.slots()[idx];
        const off: usize = s.offset + s.key_len;
        std.mem.writeInt(u64, self.bytes[off..][0..8], child, .little);
    }

    pub fn updateChecksum(self: *RawPage) void {
        const h = self.header();
        h.crc32 = 0;
        // Hash header (excluding crc32) + active slot array + live payload tail
        var crc = std.hash.Crc32.init();
        crc.update(self.bytes[0..@offsetOf(PageHeader, "crc32")]);
        crc.update(self.bytes[HEADER_SIZE..self.lowerOffset()]);
        crc.update(self.bytes[h.upper..PAGE_SIZE]);
        h.crc32 = crc.final();
    }

    pub fn verifyChecksum(self: *const RawPage) bool {
        const h = self.headerConst();
        var crc = std.hash.Crc32.init();
        crc.update(self.bytes[0..@offsetOf(PageHeader, "crc32")]);
        crc.update(self.bytes[HEADER_SIZE..self.lowerOffset()]);
        crc.update(self.bytes[h.upper..PAGE_SIZE]);
        return crc.final() == h.crc32;
    }

    /// Reclaims fragmented space inside a slotted page by packing live records tightly at PAGE_SIZE.
    pub fn compact(self: *RawPage) void {
        var tmp: [PAGE_SIZE]u8 = undefined;
        const n: usize = self.headerConst().num_keys;
        var dst_up: usize = PAGE_SIZE;
        const sl = self.slots();
        for (0..n) |i| {
            const klen: usize = sl[i].key_len;
            const vlen: usize = sl[i].val_len;
            const rec_len = klen + vlen;
            dst_up -= rec_len;
            const src_off: usize = sl[i].offset;
            @memcpy(tmp[dst_up .. dst_up + rec_len], self.bytes[src_off .. src_off + rec_len]);
            sl[i].offset = @intCast(dst_up);
        }
        if (dst_up < PAGE_SIZE) {
            @memcpy(self.bytes[dst_up..PAGE_SIZE], tmp[dst_up..PAGE_SIZE]);
        }
        self.header().upper = @intCast(dst_up);
    }

    /// Returns true if inserting a record of size (klen + vlen) fits after optional compaction.
    pub fn canFit(self: *const RawPage, klen: usize, vlen: usize) bool {
        const need = SLOT_SIZE + klen + vlen;
        if (self.freeSpace() >= need) return true;
        // Compute live bytes
        const n: usize = self.headerConst().num_keys;
        var used: usize = HEADER_SIZE + (n + 1) * SLOT_SIZE + klen + vlen;
        const sl = self.slotsConst();
        for (0..n) |i| {
            used += @as(usize, sl[i].key_len) + @as(usize, sl[i].val_len);
        }
        return used <= PAGE_SIZE;
    }

    pub fn insertAt(self: *RawPage, idx: usize, key: []const u8, payload: []const u8) bool {
        const rec_len = key.len + payload.len;
        const need = SLOT_SIZE + rec_len;
        if (self.freeSpace() < need) {
            self.compact();
            if (self.freeSpace() < need) return false;
        }
        const h = self.header();
        const n: usize = h.num_keys;
        const new_up: usize = @as(usize, h.upper) - rec_len;
        @memcpy(self.bytes[new_up .. new_up + key.len], key);
        if (payload.len > 0) {
            @memcpy(self.bytes[new_up + key.len .. new_up + rec_len], payload);
        }
        h.upper = @intCast(new_up);

        const sl = self.slots();
        if (idx < n) {
            std.mem.copyBackwards(SlotEntry, sl[idx + 1 .. n + 1], sl[idx..n]);
        }
        sl[idx] = .{
            .prefix = keyPrefix(key),
            .offset = @intCast(new_up),
            .key_len = @intCast(key.len),
            .val_len = @intCast(payload.len),
        };
        h.num_keys = @intCast(n + 1);
        return true;
    }

    pub fn updateLeafValAt(self: *RawPage, idx: usize, key: []const u8, val: []const u8) bool {
        const sl = self.slots();
        // Fast in-place overwrite if same or smaller size
        if (val.len <= sl[idx].val_len and key.len == sl[idx].key_len) {
            const off: usize = sl[idx].offset + key.len;
            @memcpy(self.bytes[off .. off + val.len], val);
            sl[idx].val_len = @intCast(val.len);
            return true;
        }
        // Otherwise allocate fresh space at upper (compacting if needed)
        const rec_len = key.len + val.len;
        if (self.freeSpace() < rec_len) {
            // Temporarily zero old slot size before compacting? Better: remove & re-insert
            self.deleteAt(idx);
            return self.insertAt(idx, key, val);
        }
        const h = self.header();
        const new_up: usize = @as(usize, h.upper) - rec_len;
        @memcpy(self.bytes[new_up .. new_up + key.len], key);
        @memcpy(self.bytes[new_up + key.len .. new_up + rec_len], val);
        h.upper = @intCast(new_up);
        sl[idx].offset = @intCast(new_up);
        sl[idx].val_len = @intCast(val.len);
        return true;
    }

    pub fn deleteAt(self: *RawPage, idx: usize) void {
        const h = self.header();
        const n: usize = h.num_keys;
        if (idx >= n) return;
        const sl = self.slots();
        if (idx + 1 < n) {
            std.mem.copyForwards(SlotEntry, sl[idx .. n - 1], sl[idx + 1 .. n]);
        }
        h.num_keys = @intCast(n - 1);
    }

    pub fn usedBytes(self: *const RawPage) usize {
        const n: usize = self.headerConst().num_keys;
        var used: usize = HEADER_SIZE + n * SLOT_SIZE;
        const sl = self.slotsConst();
        for (0..n) |i| {
            used += @as(usize, sl[i].key_len) + @as(usize, sl[i].val_len);
        }
        return used;
    }
};

/// Big-endian 8-byte key prefix for fast lexicographical SIMD comparison.
pub inline fn keyPrefix(key: []const u8) u64 {
    var buf: [8]u8 = .{ 0, 0, 0, 0, 0, 0, 0, 0 };
    const n = @min(key.len, 8);
    for (0..n) |i| {
        buf[i] = key[i];
    }
    return std.mem.readInt(u64, &buf, .big);
}

pub inline fn compareKeys(a: []const u8, b: []const u8) std.math.Order {
    return std.mem.order(u8, a, b);
}

pub const SearchResult = struct {
    idx: usize,
    found: bool,
};

/// SIMD-accelerated lower-bound key search inside a slotted B+Tree page.
/// Uses 4-wide @Vector(4, u32) high-prefix screening for small ranges and
/// binary search with prefix short-circuiting for larger nodes.
pub fn findSlot(page: *const RawPage, key: []const u8, is_branch: bool) SearchResult {
    const n: usize = page.headerConst().num_keys;
    if (n == 0) return .{ .idx = 0, .found = false };

    const target_pref = keyPrefix(key);
    const sl = page.slotsConst();

    // Branch pages have slot 0 as the sentinel minimum separator key (empty key).
    var lo: usize = if (is_branch) 1 else 0;
    var hi: usize = n;

    // Binary search until window shrinks to <= 8 slots, then SIMD 4-wide prefix scan
    while (hi - lo > 8) {
        const mid = lo + ((hi - lo) >> 1);
        const sp = sl[mid].prefix;
        const ord: std.math.Order = if (sp < target_pref)
            .lt
        else if (sp > target_pref)
            .gt
        else
            compareKeys(page.keyAt(mid), key);

        switch (ord) {
            .lt => lo = mid + 1,
            .gt => hi = mid,
            .eq => return .{ .idx = mid, .found = true },
        }
    }

    // SIMD 4-lane prefix comparison on the remaining window
    const target_hi32: u32 = @truncate(target_pref >> 32);
    const v_target: @Vector(4, u32) = @splat(target_hi32);
    while (lo + 4 <= hi) {
        const v_pref: @Vector(4, u32) = .{
            @truncate(sl[lo].prefix >> 32),
            @truncate(sl[lo + 1].prefix >> 32),
            @truncate(sl[lo + 2].prefix >> 32),
            @truncate(sl[lo + 3].prefix >> 32),
        };
        const lt_mask = v_pref < v_target;
        // Count how many lanes are strictly less than target_hi32
        const bits: u4 = @bitCast(lt_mask);
        if (bits == 0b1111) {
            lo += 4;
        } else {
            break;
        }
    }

    // Exact linear refinement on <= 8 elements
    while (lo < hi) : (lo += 1) {
        const sp = sl[lo].prefix;
        const ord: std.math.Order = if (sp < target_pref)
            .lt
        else if (sp > target_pref)
            .gt
        else
            compareKeys(page.keyAt(lo), key);

        switch (ord) {
            .lt => continue,
            .eq => return .{ .idx = lo, .found = true },
            .gt => return .{ .idx = lo, .found = false },
        }
    }
    return .{ .idx = lo, .found = false };
}
