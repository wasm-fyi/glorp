// Variable-length tuple packer in a 4 KiB slotted page with delete compaction.

const PAGE_BYTES = 4096;
const MAX_SLOTS = 64;

const Slot = struct {
    off: u16,
    len: u16,
};

fn compactPage(page: *[PAGE_BYTES]u8, tmp: *[PAGE_BYTES]u8, slots: *[MAX_SLOTS]Slot, n_slots: usize) usize {
    var cursor: usize = PAGE_BYTES;
    for (0..n_slots) |i| {
        if (slots[i].len == 0) continue;
        const l: usize = slots[i].len;
        const old_off: usize = slots[i].off;
        cursor -= l;
        @memcpy(tmp[cursor .. cursor + l], page[old_off .. old_off + l]);
        slots[i].off = @intCast(cursor);
    }
    const used = PAGE_BYTES - cursor;
    if (used > 0) {
        @memcpy(page[cursor..PAGE_BYTES], tmp[cursor..PAGE_BYTES]);
    }
    return cursor;
}

export fn benchmark() u32 {
    var page: [PAGE_BYTES]u8 = undefined;
    var scratch: [PAGE_BYTES]u8 = undefined;
    var slots: [MAX_SLOTS]Slot = undefined;
    var rec_buf: [96]u8 = undefined;

    for (0..PAGE_BYTES) |i| page[i] = 0;
    for (0..MAX_SLOTS) |i| slots[i] = .{ .off = 0, .len = 0 };

    var seed: u32 = 0x5107_7ED0;
    var free_end: usize = PAGE_BYTES;
    var num_slots: usize = 0;
    var compactions: u32 = 0;
    var inserts: u32 = 0;

    for (0..220) |op| {
        seed = seed *% 1664525 +% 1013904223;
        if ((op % 3) == 2 and num_slots > 0) {
            const victim = (seed >> 16) % num_slots;
            slots[victim].len = 0;
        } else {
            const rlen: usize = 16 + ((seed >> 16) & 63);
            for (0..rlen) |k| {
                rec_buf[k] = @intCast(((seed >> 8) +% @as(u32, @intCast(k * 7))) & 0xFF);
            }
            const hdr_end = (num_slots + 1) * 4;
            if (free_end < hdr_end + rlen) {
                free_end = compactPage(&page, &scratch, &slots, num_slots);
                compactions +%= 1;
            }
            if (free_end >= hdr_end + rlen) {
                var target = num_slots;
                for (0..num_slots) |i| {
                    if (slots[i].len == 0) {
                        target = i;
                        break;
                    }
                }
                if (target < MAX_SLOTS) {
                    free_end -= rlen;
                    @memcpy(page[free_end .. free_end + rlen], rec_buf[0..rlen]);
                    slots[target] = .{ .off = @intCast(free_end), .len = @intCast(rlen) };
                    if (target == num_slots) num_slots += 1;
                    inserts +%= 1;
                }
            }
        }
    }

    var hash: u32 = (inserts << 16) ^ compactions;
    for (0..num_slots) |i| {
        if (slots[i].len > 0) {
            const o: usize = slots[i].off;
            const l: usize = slots[i].len;
            hash = (hash *% 31) ^ page[o] ^ page[o + l - 1] ^ @as(u32, @intCast(l));
        }
    }
    return hash;
}
