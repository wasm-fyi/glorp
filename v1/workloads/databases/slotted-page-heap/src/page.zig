const std = @import("std");

pub const PAGE_SIZE: usize = 8192;
pub const HEADER_SIZE: usize = 24;
pub const LINE_PTR_SIZE: usize = 4;

pub const LpFlags = enum(u2) {
    unused = 0,
    normal = 1,
    redirect = 2,
    dead = 3,
};

pub const LinePointer = packed struct(u32) {
    offset: u15,
    flags: LpFlags,
    length: u15,
};

pub const PageHeader = extern struct {
    lsn: u64,
    checksum: u32,
    lower: u16,
    upper: u16,
    special: u16,
    flags: u16,
    slot_count: u16,
    dead_bytes: u16,
};

pub const UpdateOutcome = enum {
    updated_in_place,
    updated_relocated_in_page,
    needs_other_page,
    invalid_slot,
};

fn align4(n: usize) usize {
    return (n + 3) & ~@as(usize, 3);
}

pub const SlottedPage = struct {
    data: [PAGE_SIZE]u8,

    pub fn init(self: *SlottedPage) void {
        @memset(&self.data, 0);
        const hdr = self.headerMut();
        hdr.lsn = 1;
        hdr.checksum = 0;
        hdr.lower = HEADER_SIZE;
        hdr.upper = PAGE_SIZE;
        hdr.special = PAGE_SIZE;
        hdr.flags = 0;
        hdr.slot_count = 0;
        hdr.dead_bytes = 0;
    }

    pub fn header(self: *const SlottedPage) *const PageHeader {
        return @ptrCast(@alignCast(&self.data[0]));
    }

    pub fn headerMut(self: *SlottedPage) *PageHeader {
        return @ptrCast(@alignCast(&self.data[0]));
    }

    pub fn getLinePtr(self: *const SlottedPage, slot: u16) LinePointer {
        const off = HEADER_SIZE + @as(usize, slot) * LINE_PTR_SIZE;
        const raw = std.mem.readInt(u32, self.data[off..][0..4], .little);
        return @bitCast(raw);
    }

    pub fn setLinePtr(self: *SlottedPage, slot: u16, lp: LinePointer) void {
        const off = HEADER_SIZE + @as(usize, slot) * LINE_PTR_SIZE;
        const raw: u32 = @bitCast(lp);
        std.mem.writeInt(u32, self.data[off..][0..4], raw, .little);
    }

    pub fn freeContiguous(self: *const SlottedPage) usize {
        const hdr = self.header();
        if (hdr.upper <= hdr.lower) return 0;
        return @as(usize, hdr.upper - hdr.lower);
    }

    pub fn freeTotal(self: *const SlottedPage) usize {
        return self.freeContiguous() + @as(usize, self.header().dead_bytes);
    }

    pub fn computeChecksum(self: *const SlottedPage) u32 {
        var hasher = std.hash.Crc32.init();
        hasher.update(self.data[0..8]); // lsn
        hasher.update(self.data[12..PAGE_SIZE]); // skip checksum field [8..12]
        return hasher.final();
    }

    pub fn sealChecksum(self: *SlottedPage) void {
        const crc = self.computeChecksum();
        self.headerMut().checksum = crc;
    }

    pub fn verifyChecksum(self: *const SlottedPage) bool {
        return self.header().checksum == self.computeChecksum();
    }

    /// Defragments live tuples tightly toward PAGE_SIZE, preserving all slot IDs.
    pub fn compact(self: *SlottedPage, scratch: *[PAGE_SIZE]u8) void {
        @memset(scratch, 0);
        const hdr = self.header();
        var new_upper: usize = hdr.special;

        var s: u16 = 0;
        while (s < hdr.slot_count) : (s += 1) {
            var lp = self.getLinePtr(s);
            if (lp.flags == .normal) {
                const len: usize = lp.length;
                const alen = align4(len);
                new_upper -= alen;
                const src = self.data[lp.offset..][0..len];
                @memcpy(scratch[new_upper..][0..len], src);
                lp.offset = @intCast(new_upper);
            } else if (lp.flags == .dead) {
                // Reclaim dead slot for future line-pointer reuse while keeping slot indices intact
                lp.flags = .unused;
                lp.offset = 0;
                lp.length = 0;
            }
            const lp_off = HEADER_SIZE + @as(usize, s) * LINE_PTR_SIZE;
            const raw: u32 = @bitCast(lp);
            std.mem.writeInt(u32, scratch[lp_off..][0..4], raw, .little);
        }

        // Copy header + line pointers + compacted tuples back
        @memcpy(scratch[0..HEADER_SIZE], self.data[0..HEADER_SIZE]);
        @memcpy(&self.data, scratch);
        const hmut = self.headerMut();
        hmut.upper = @intCast(new_upper);
        hmut.dead_bytes = 0;
        hmut.lsn += 1;
    }

    fn findReusableSlot(self: *const SlottedPage) ?u16 {
        const sc = self.header().slot_count;
        var s: u16 = 0;
        while (s < sc) : (s += 1) {
            const lp = self.getLinePtr(s);
            if (lp.flags == .unused) return s;
        }
        return null;
    }

    pub fn insertTuple(self: *SlottedPage, payload: []const u8, scratch: *[PAGE_SIZE]u8) ?u16 {
        if (payload.len == 0 or payload.len > 2048) return null;
        const alen = align4(payload.len);

        const reuse = self.findReusableSlot();
        const lp_need: usize = if (reuse != null) 0 else LINE_PTR_SIZE;
        const needed = alen + lp_need;

        if (self.freeContiguous() < needed) {
            if (self.freeTotal() < needed) return null;
            self.compact(scratch);
            // After compaction, dead slots became unused, check again
            const reuse2 = self.findReusableSlot();
            const lp_need2: usize = if (reuse2 != null) 0 else LINE_PTR_SIZE;
            if (self.freeContiguous() < alen + lp_need2) return null;
        }

        const slot: u16 = self.findReusableSlot() orelse blk: {
            const hdr = self.headerMut();
            const idx = hdr.slot_count;
            hdr.slot_count += 1;
            hdr.lower += LINE_PTR_SIZE;
            break :blk idx;
        };

        const hdr = self.headerMut();
        const new_upper: usize = @as(usize, hdr.upper) - alen;
        hdr.upper = @intCast(new_upper);
        @memcpy(self.data[new_upper..][0..payload.len], payload);
        self.setLinePtr(slot, .{
            .offset = @intCast(new_upper),
            .flags = .normal,
            .length = @intCast(payload.len),
        });
        hdr.lsn += 1;
        return slot;
    }

    pub fn readTuple(self: *const SlottedPage, slot: u16) ?[]const u8 {
        if (slot >= self.header().slot_count) return null;
        const lp = self.getLinePtr(slot);
        if (lp.flags != .normal) return null;
        return self.data[lp.offset..][0..lp.length];
    }

    pub fn deleteTuple(self: *SlottedPage, slot: u16) bool {
        if (slot >= self.header().slot_count) return false;
        var lp = self.getLinePtr(slot);
        if (lp.flags != .normal) return false;
        const alen = align4(lp.length);
        lp.flags = .dead;
        self.setLinePtr(slot, lp);
        const hdr = self.headerMut();
        hdr.dead_bytes += @intCast(alen);
        hdr.lsn += 1;
        return true;
    }

    pub fn updateTuple(
        self: *SlottedPage,
        slot: u16,
        new_payload: []const u8,
        scratch: *[PAGE_SIZE]u8,
    ) UpdateOutcome {
        if (slot >= self.header().slot_count or new_payload.len == 0 or new_payload.len > 2048) {
            return .invalid_slot;
        }
        var lp = self.getLinePtr(slot);
        if (lp.flags != .normal) return .invalid_slot;

        const old_alen = align4(lp.length);
        const new_alen = align4(new_payload.len);

        // 1. In-place update when new aligned size fits inside old allocation
        if (new_alen <= old_alen) {
            @memcpy(self.data[lp.offset..][0..new_payload.len], new_payload);
            lp.length = @intCast(new_payload.len);
            self.setLinePtr(slot, lp);
            const hdr = self.headerMut();
            hdr.dead_bytes += @intCast(old_alen - new_alen);
            hdr.lsn += 1;
            return .updated_in_place;
        }

        // 2. Relocate tuple payload within the same page (compacting if fragmented)
        if (self.freeContiguous() < new_alen) {
            if (self.freeTotal() + old_alen < new_alen) {
                return .needs_other_page;
            }
            // Mark old tuple dead first so compact() reclaims its space, then re-allocate on this slot
            lp.flags = .dead;
            self.setLinePtr(slot, lp);
            self.headerMut().dead_bytes += @intCast(old_alen);
            self.compact(scratch);
            if (self.freeContiguous() < new_alen) {
                return .needs_other_page;
            }
        } else {
            self.headerMut().dead_bytes += @intCast(old_alen);
        }

        const hdr = self.headerMut();
        const new_upper: usize = @as(usize, hdr.upper) - new_alen;
        hdr.upper = @intCast(new_upper);
        @memcpy(self.data[new_upper..][0..new_payload.len], new_payload);
        self.setLinePtr(slot, .{
            .offset = @intCast(new_upper),
            .flags = .normal,
            .length = @intCast(new_payload.len),
        });
        hdr.lsn += 1;
        return .updated_relocated_in_page;
    }
};
