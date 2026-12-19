const std = @import("std");
const syncmer = @import("syncmer.zig");
const corpus = @import("corpus.zig");

const GENOME_LEN: usize = 32768;
const READ_LEN: usize = 512;
const NUM_READS: usize = 64;

var g_heap_buf: [768 * 1024]u8 = undefined;
var g_genome: [GENOME_LEN]u8 = undefined;
var g_read: [READ_LEN]u8 = undefined;

fn fnv64(h: u64, v: u64) u64 {
    return (h ^ v) *% 1099511628211;
}

fn lessHash(_: void, a: u64, b: u64) bool {
    return a < b;
}

fn extractSortedUniqueHashes(
    hits: []const syncmer.SyncmerHit,
    alloc: std.mem.Allocator,
) ![]u64 {
    const arr = try alloc.alloc(u64, hits.len);
    for (hits, 0..) |ht, i| {
        arr[i] = ht.kmer_hash;
    }
    std.sort.pdq(u64, arr, {}, lessHash);
    if (arr.len == 0) return arr[0..0];
    var w: usize = 1;
    for (arr[1..]) |val| {
        if (val != arr[w - 1]) {
            arr[w] = val;
            w += 1;
        }
    }
    return arr[0..w];
}

fn countContainment(sorted_ref: []const u64, sorted_query: []const u64) usize {
    var i: usize = 0;
    var j: usize = 0;
    var shared: usize = 0;
    while (i < sorted_ref.len and j < sorted_query.len) {
        if (sorted_ref[i] == sorted_query[j]) {
            shared += 1;
            i += 1;
            j += 1;
        } else if (sorted_ref[i] < sorted_query[j]) {
            i += 1;
        } else {
            j += 1;
        }
    }
    return shared;
}

fn runScheme(
    k: usize,
    s: usize,
    kind: syncmer.SyncmerKind,
    open_offset: usize,
    alloc: std.mem.Allocator,
) !u64 {
    var ref_hits: std.ArrayListUnmanaged(syncmer.SyncmerHit) = .empty;
    try syncmer.extractSyncmers(&g_genome, k, s, kind, open_offset, &ref_hits, alloc);
    const ref_hashes = try extractSortedUniqueHashes(ref_hits.items, alloc);

    var h: u64 = 14695981039346656037;
    h = fnv64(h, ref_hits.items.len);
    h = fnv64(h, ref_hashes.len);

    var total_read_seeds: usize = 0;
    var total_conserved: usize = 0;

    var r: usize = 0;
    while (r < NUM_READS) : (r += 1) {
        corpus.sampleMutatedRead(&g_genome, &g_read, r, 0x77A3B12091CAFE00);

        var r_hits: std.ArrayListUnmanaged(syncmer.SyncmerHit) = .empty;
        try syncmer.extractSyncmers(&g_read, k, s, kind, open_offset, &r_hits, alloc);

        // Self-verify ring-buffer syncmers against brute-force oracle on first 4 reads
        if (r < 4) {
            if (!syncmer.verifySyncmersBrute(&g_read, k, s, kind, open_offset, r_hits.items)) {
                return 0xDEAD_0010 | @as(u64, r);
            }
        }

        const r_hashes = try extractSortedUniqueHashes(r_hits.items, alloc);
        const shared = countContainment(ref_hashes, r_hashes);
        total_read_seeds += r_hashes.len;
        total_conserved += shared;

        h = fnv64(h, (@as(u64, r_hits.items.len) << 32) | (@as(u64, shared) << 16) | @as(u64, r_hashes.len));
        for (r_hits.items) |ht| {
            h = fnv64(h, ht.kmer_hash ^ (@as(u64, ht.pos) << 1) ^ @as(u64, ht.strand));
        }
    }

    h = fnv64(h, total_read_seeds);
    h = fnv64(h, total_conserved);
    return h;
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_heap_buf);
    const alloc = fba.allocator();

    corpus.generateGenome(&g_genome, 0x1234567890ABCDEF);

    var h: u64 = 14695981039346656037;

    // 1. Closed (21, 9)-syncmers (min s-mer at offset 0 or 12)
    fba.reset();
    const h1 = runScheme(21, 9, .closed, 0, alloc) catch return 0xDEAD_0001;
    h = fnv64(h, h1);

    // 2. Open (21, 9)-syncmers with offset t = 6 (middle-anchored, mutation-tolerant)
    fba.reset();
    const h2 = runScheme(21, 9, .open, 6, alloc) catch return 0xDEAD_0002;
    h = fnv64(h, h2);

    // 3. Closed (25, 11)-syncmers (min s-mer at offset 0 or 14)
    fba.reset();
    const h3 = runScheme(25, 11, .closed, 0, alloc) catch return 0xDEAD_0003;
    h = fnv64(h, h3);

    return h;
}
