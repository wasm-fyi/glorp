const std = @import("std");
const radix = @import("radix4_trie.zig");
const corpus = @import("corpus.zig");

var arena_storage: [1024 * 1024]u8 = undefined;
var records_storage: [1400]corpus.KVRecord = undefined;

fn mixU64(h: *std.hash.Fnv1a_64, v: u64) void {
    var b: [8]u8 = undefined;
    var i: usize = 0;
    while (i < 8) : (i += 1) {
        b[i] = @intCast((v >> @intCast(i * 8)) & 0xFF);
    }
    h.update(&b);
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_storage);
    const alloc = fba.allocator();

    var trie = radix.Radix4Trie.init(alloc) catch @trap();
    const rec_count = corpus.synthesizeRecords(&records_storage);

    // Phase 1: Insert all records (some duplicates update values)
    for (records_storage[0..rec_count], 0..) |*rec, idx| {
        const key = rec.key_buf[0..rec.key_len];
        const inserted = trie.put(key, rec.val) catch @trap();
        if (!inserted) {
            // Update existing duplicate record in reference array to keep oracle consistent
            var j: usize = 0;
            while (j < idx) : (j += 1) {
                if (records_storage[j].active and std.mem.eql(u8, records_storage[j].key_buf[0..records_storage[j].key_len], key)) {
                    records_storage[j].val = rec.val;
                }
            }
            rec.active = false;
        }
    }

    // Phase 2: Point lookups for every active record
    for (records_storage[0..rec_count]) |rec| {
        if (!rec.active) continue;
        const got = trie.get(rec.key_buf[0..rec.key_len]) orelse @trap();
        if (got != rec.val) @trap();
    }

    // Phase 3: Delete ~25% of keys to exercise path merging & re-compression
    var deleted_count: u64 = 0;
    for (records_storage[0..rec_count], 0..) |*rec, idx| {
        if (!rec.active) continue;
        if ((idx & 3) == 1) {
            const ok = trie.delete(rec.key_buf[0..rec.key_len]) catch @trap();
            if (!ok) @trap();
            rec.active = false;
            deleted_count += 1;
            if (trie.get(rec.key_buf[0..rec.key_len]) != null) @trap();
        }
    }

    // Re-verify remaining active keys after deletions
    var active_count: usize = 0;
    for (records_storage[0..rec_count]) |rec| {
        if (!rec.active) continue;
        active_count += 1;
        const v = trie.get(rec.key_buf[0..rec.key_len]) orelse @trap();
        if (v != rec.val) @trap();
    }
    if (trie.len != active_count) @trap();

    var h = std.hash.Fnv1a_64.init();
    mixU64(&h, trie.len);
    mixU64(&h, trie.splits);
    mixU64(&h, trie.merges);
    mixU64(&h, deleted_count);

    // Phase 4: Prefix cursor range scans verifying strict lexicographical order
    const prefixes = [_][]const u8{ "", "/api/v1", "/api/v2/t2", "/catalog", "B" };
    for (prefixes) |pfx| {
        var cur = radix.Radix4Trie.PrefixCursor.init(&trie, pfx);
        var prev_buf: [radix.MAX_KEY_BYTES]u8 = undefined;
        var prev_len: usize = 0;
        var has_prev = false;
        var scan_cnt: u64 = 0;

        while (cur.next()) |entry| {
            if (!std.mem.startsWith(u8, entry.key, pfx)) @trap();
            if (has_prev) {
                if (std.mem.order(u8, prev_buf[0..prev_len], entry.key) != .lt) @trap();
            }
            @memcpy(prev_buf[0..entry.key.len], entry.key);
            prev_len = entry.key.len;
            has_prev = true;
            scan_cnt += 1;
            h.update(entry.key);
            mixU64(&h, entry.value);
        }
        if (pfx.len == 0 and scan_cnt != trie.len) @trap();
        mixU64(&h, scan_cnt);
    }

    // Phase 5: Longest-Prefix Match queries verified against linear oracle
    const queries = [_][]const u8{
        "/api/v1/t0/tables/123/extra",
        "/api/v2/t3/unknown/path",
        "/catalog/t1/missing",
        "/metrics/t9/other",
        "/nonexistent/route",
    };
    for (queries) |q| {
        const lpm = trie.longestPrefixMatch(q);
        var best_len: usize = 0;
        var best_val: u64 = 0;
        var found_ref = false;
        for (records_storage[0..rec_count]) |rec| {
            if (!rec.active) continue;
            const k = rec.key_buf[0..rec.key_len];
            if (std.mem.startsWith(u8, q, k)) {
                if (!found_ref or k.len > best_len) {
                    best_len = k.len;
                    best_val = rec.val;
                    found_ref = true;
                }
            }
        }
        if (found_ref) {
            const m = lpm orelse @trap();
            if (m.key_len != best_len or m.value != best_val) @trap();
            mixU64(&h, m.key_len);
            mixU64(&h, m.value);
        } else {
            if (lpm != null) @trap();
            mixU64(&h, 0xFFFF_FFFF);
        }
    }

    return h.final();
}
