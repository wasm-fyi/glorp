const heap_mod = @import("heap.zig");
const pg = @import("page.zig");

const MAX_RECORDS: usize = 768;

const RecordMeta = struct {
    tid: heap_mod.Tid,
    len: u16,
    expected_fnv: u64,
    alive: bool,
};

var g_heap: heap_mod.SlottedHeap = undefined;
var g_records: [MAX_RECORDS]RecordMeta = undefined;
var g_payload_buf: [512]u8 = undefined;

fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn fnv1aBytes(data: []const u8) u64 {
    var h: u64 = 14695981039346656037;
    for (data) |b| {
        h ^= b;
        h *%= 1099511628211;
    }
    return h;
}

fn fnv1aU64(h: u64, v: u64) u64 {
    return (h ^ v) *% 1099511628211;
}

fn fillPayload(buf: []u8, len: usize, rng: *u64) u64 {
    var i: usize = 0;
    while (i < len) : (i += 1) {
        const w = splitmix64(rng);
        buf[i] = @truncate((w ^ (i *% 31)) & 0xFF);
    }
    return fnv1aBytes(buf[0..len]);
}

export fn benchmark() u64 {
    g_heap.init();
    var rng: u64 = 0x51077E00_8192_CAFE;
    var active_count: usize = 0;

    // 1. Insert 640 variable-length tuples (24..192 bytes) across 16 x 8KB pages
    var idx: usize = 0;
    while (idx < 640) : (idx += 1) {
        const plen: usize = 24 + @as(usize, @truncate(splitmix64(&rng) % 169));
        const h = fillPayload(&g_payload_buf, plen, &rng);
        const tid = g_heap.insert(g_payload_buf[0..plen], idx % heap_mod.NUM_PAGES) orelse {
            return 0xDEAD000100000000 | @as(u64, idx);
        };
        g_records[idx] = .{
            .tid = tid,
            .len = @intCast(plen),
            .expected_fnv = h,
            .alive = true,
        };
        active_count += 1;
    }

    // 2. Delete every 3rd tuple to create fragmented dead space, then run mixed updates & inserts
    var step: usize = 0;
    while (step < 640) : (step += 1) {
        if ((step % 3) == 0 and g_records[step].alive) {
            if (!g_heap.delete(g_records[step].tid)) {
                return 0xDEAD000200000000 | @as(u64, step);
            }
            g_records[step].alive = false;
            active_count -= 1;
        } else if ((step % 5) == 1 and g_records[step].alive) {
            // Alternate between shrinking (in-place) and growing (relocating/compacting) updates
            const new_len: usize = if ((step & 1) == 0)
                16 + @as(usize, @truncate(splitmix64(&rng) % 24))
            else
                140 + @as(usize, @truncate(splitmix64(&rng) % 180));
            const h = fillPayload(&g_payload_buf, new_len, &rng);
            if (!g_heap.update(&g_records[step].tid, g_payload_buf[0..new_len])) {
                return 0xDEAD000300000000 | @as(u64, step);
            }
            g_records[step].len = @intCast(new_len);
            g_records[step].expected_fnv = h;
        }
    }

    // 3. Insert 128 more larger tuples (forcing automatic page compaction to reclaim dead space)
    while (idx < MAX_RECORDS) : (idx += 1) {
        const plen: usize = 80 + @as(usize, @truncate(splitmix64(&rng) % 200));
        const h = fillPayload(&g_payload_buf, plen, &rng);
        const tid = g_heap.insert(g_payload_buf[0..plen], idx % heap_mod.NUM_PAGES) orelse {
            return 0xDEAD000400000000 | @as(u64, idx);
        };
        g_records[idx] = .{
            .tid = tid,
            .len = @intCast(plen),
            .expected_fnv = h,
            .alive = true,
        };
        active_count += 1;
    }

    // 4. Compact remaining fragmented pages and seal + verify page CRC32 checksums
    g_heap.compactAllFragmented(32);

    var digest: u64 = 14695981039346656037;
    for (&g_heap.pages, 0..) |*p, pid| {
        if (!p.verifyChecksum()) {
            return 0xDEAD000500000000 | @as(u64, pid);
        }
        digest = fnv1aU64(digest, p.header().lsn);
        digest = fnv1aU64(digest, p.header().checksum);
        digest = fnv1aU64(digest, p.header().upper);
    }

    // 5. Verify 100% byte-for-byte integrity of all surviving tuples
    var verified_live: usize = 0;
    for (g_records) |rec| {
        const got = g_heap.read(rec.tid);
        if (rec.alive) {
            const slice = got orelse return 0xDEAD000600000001;
            if (slice.len != rec.len or fnv1aBytes(slice) != rec.expected_fnv) {
                return 0xDEAD000600000002;
            }
            verified_live += 1;
            digest = fnv1aU64(digest, rec.expected_fnv);
        } else {
            // Note: cross-page update or reused slot might be occupied by a later record,
            // so we only check exact match for all `alive` records.
        }
    }

    if (verified_live != active_count) return 0xDEAD000700000000;

    digest = fnv1aU64(digest, g_heap.stats.inserts);
    digest = fnv1aU64(digest, g_heap.stats.updates_in_place);
    digest = fnv1aU64(digest, g_heap.stats.updates_in_page);
    digest = fnv1aU64(digest, g_heap.stats.updates_cross_page);
    digest = fnv1aU64(digest, g_heap.stats.deletes);
    digest = fnv1aU64(digest, g_heap.stats.compactions);
    return digest;
}
