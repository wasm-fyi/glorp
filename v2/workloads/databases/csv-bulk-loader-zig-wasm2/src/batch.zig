const std = @import("std");
const Crc32 = std.hash.Crc32;

pub const BATCH_CAP: usize = 128;
pub const BITMAP_BYTES: usize = (BATCH_CAP + 7) / 8;
pub const ARENA_CAP: usize = 8192;
pub const PAGE_MAGIC: u32 = 0x4353_5650; // "CSVP"

pub const BatchError = error{
    BatchFull,
    StringArenaFull,
    PageBufferTooSmall,
};

pub const ColumnBatch = struct {
    row_count: usize,
    ids: [BATCH_CAP]i64,
    amounts: [BATCH_CAP]f64,
    active_bits: [BITMAP_BYTES]u8,
    note_valid_bits: [BITMAP_BYTES]u8,

    sku_offsets: [BATCH_CAP + 1]u32,
    sku_arena: [ARENA_CAP]u8,
    sku_len: usize,

    note_offsets: [BATCH_CAP + 1]u32,
    note_arena: [ARENA_CAP]u8,
    note_len: usize,

    pub fn reset(self: *ColumnBatch) void {
        self.row_count = 0;
        @memset(&self.active_bits, 0);
        @memset(&self.note_valid_bits, 0);
        self.sku_offsets[0] = 0;
        self.sku_len = 0;
        self.note_offsets[0] = 0;
        self.note_len = 0;
    }

    pub fn appendRow(
        self: *ColumnBatch,
        id: i64,
        sku: []const u8,
        amount: f64,
        active: bool,
        note: ?[]const u8,
    ) BatchError!void {
        const r = self.row_count;
        if (r >= BATCH_CAP) return BatchError.BatchFull;
        if (self.sku_len + sku.len > ARENA_CAP) return BatchError.StringArenaFull;

        self.ids[r] = id;
        self.amounts[r] = amount;

        if (active) {
            self.active_bits[r >> 3] |= @as(u8, 1) << @as(u3, @truncate(r & 7));
        }

        @memcpy(self.sku_arena[self.sku_len .. self.sku_len + sku.len], sku);
        self.sku_len += sku.len;
        self.sku_offsets[r + 1] = @intCast(self.sku_len);

        if (note) |n| {
            if (self.note_len + n.len > ARENA_CAP) return BatchError.StringArenaFull;
            self.note_valid_bits[r >> 3] |= @as(u8, 1) << @as(u3, @truncate(r & 7));
            @memcpy(self.note_arena[self.note_len .. self.note_len + n.len], n);
            self.note_len += n.len;
        }
        self.note_offsets[r + 1] = @intCast(self.note_len);
        self.row_count = r + 1;
    }

    /// Serialize typed columnar batch into a binary database tuple page with CRC-32 trailer.
    pub fn packTuplePage(self: *const ColumnBatch, batch_id: u32, out: []u8) BatchError!struct {
        bytes: usize,
        crc32: u32,
    } {
        const n = self.row_count;
        const bitmap_len = (n + 7) / 8;
        const header_len: usize = 24;
        const total_needed = header_len +
            (n * 8) + // ids
            (n * 8) + // amounts (IEEE-754 u64 bits)
            bitmap_len + // active_bits
            bitmap_len + // note_valid_bits
            ((n + 1) * 4) + // sku_offsets
            self.sku_len + // sku bytes
            ((n + 1) * 4) + // note_offsets
            self.note_len + // note bytes
            4; // CRC32 trailer

        if (total_needed > out.len) return BatchError.PageBufferTooSmall;

        var pos: usize = 0;
        const writeU32 = struct {
            fn f(buf: []u8, p: *usize, v: u32) void {
                std.mem.writeInt(u32, buf[p.*..][0..4], v, .little);
                p.* += 4;
            }
        }.f;
        const writeU64 = struct {
            fn f(buf: []u8, p: *usize, v: u64) void {
                std.mem.writeInt(u64, buf[p.*..][0..8], v, .little);
                p.* += 8;
            }
        }.f;

        // 24-byte page header
        writeU32(out, &pos, PAGE_MAGIC);
        writeU32(out, &pos, batch_id);
        writeU32(out, &pos, @intCast(n));
        writeU32(out, &pos, @intCast(bitmap_len));
        writeU32(out, &pos, @intCast(self.sku_len));
        writeU32(out, &pos, @intCast(self.note_len));

        // Typed column 0: i64 ids
        for (self.ids[0..n]) |id| {
            writeU64(out, &pos, @bitCast(id));
        }
        // Typed column 1: f64 amounts
        for (self.amounts[0..n]) |amt| {
            writeU64(out, &pos, @bitCast(amt));
        }
        // Typed column 2: bit-packed bools
        @memcpy(out[pos .. pos + bitmap_len], self.active_bits[0..bitmap_len]);
        pos += bitmap_len;
        // Null validity bitmap for note column
        @memcpy(out[pos .. pos + bitmap_len], self.note_valid_bits[0..bitmap_len]);
        pos += bitmap_len;
        // Typed column 3: sku offsets + arena
        for (self.sku_offsets[0 .. n + 1]) |off| {
            writeU32(out, &pos, off);
        }
        @memcpy(out[pos .. pos + self.sku_len], self.sku_arena[0..self.sku_len]);
        pos += self.sku_len;
        // Typed column 4: note offsets + arena
        for (self.note_offsets[0 .. n + 1]) |off| {
            writeU32(out, &pos, off);
        }
        @memcpy(out[pos .. pos + self.note_len], self.note_arena[0..self.note_len]);
        pos += self.note_len;

        const crc = Crc32.hash(out[0..pos]);
        writeU32(out, &pos, crc);
        return .{ .bytes = pos, .crc32 = crc };
    }
};
