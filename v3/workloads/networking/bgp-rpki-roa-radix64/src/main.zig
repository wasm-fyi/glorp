const std = @import("std");
const pfx = @import("prefix.zig");
const rpki = @import("rpki_trie.zig");
const rib_mod = @import("rib.zig");
const synth = @import("synth.zig");

/// 12 MiB 64-bit linear memory arena, reset on every benchmark() call for idempotency.
var g_arena_buf: [12 * 1024 * 1024]u8 align(16) = undefined;

pub export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_arena_buf);
    const alloc = fba.allocator();

    // Allocate Memory64 RPKI VRP radix tries and BGP Adj-RIB-In / Loc-RIB tries
    var vrp4 = rpki.VrpRadixTrie(pfx.Prefix4).init(alloc, 32000, 18000) catch return 0;
    var vrp6 = rpki.VrpRadixTrie(pfx.Prefix6).init(alloc, 20000, 12000) catch return 0;
    var rib4 = rib_mod.BgpRibTrie(pfx.Prefix4).init(alloc, 32000) catch return 0;
    var rib6 = rib_mod.BgpRibTrie(pfx.Prefix6).init(alloc, 22000) catch return 0;

    synth.runCarrierSimulation(alloc, &vrp4, &vrp6, &rib4, &rib6) catch return 0;

    // Hash Loc-RIB FIB state, prefix histograms, and RPKI ROV telemetry with Blake3
    var hasher = std.crypto.hash.Blake3.init(.{});
    rib4.digestLocRib(&hasher);
    rib6.digestLocRib(&hasher);

    var trie_meta = [_]u64{
        vrp4.node_count,
        vrp4.total_active_vrps,
        vrp6.node_count,
        vrp6.total_active_vrps,
        rib4.node_count,
        rib6.node_count,
    };
    hasher.update(std.mem.sliceAsBytes(&trie_meta));

    var digest: [32]u8 = undefined;
    hasher.final(&digest);
    return std.mem.readInt(u64, digest[0..8], .little);
}
