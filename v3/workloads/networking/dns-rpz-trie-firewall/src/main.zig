const std = @import("std");
const trie_mod = @import("trie.zig");
const cidr_mod = @import("cidr.zig");
const corpus = @import("corpus.zig");

/// 35 MiB Memory64 arena, reset on every benchmark() call for idempotency.
var g_arena_buf: [35 * 1024 * 1024]u8 align(16) = undefined;

pub export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_arena_buf);
    const alloc = fba.allocator();

    var domain_trie = trie_mod.ReversedDomainTrie.init(alloc, 1 << 20, 520_000, 6_500_000) catch return 0;
    var ns_trie = trie_mod.ReversedDomainTrie.init(alloc, 1 << 14, 8_000, 128_000) catch return 0;
    var client_cidr = cidr_mod.CidrRadixTrie.init(alloc) catch return 0;
    var resp_cidr = cidr_mod.CidrRadixTrie.init(alloc) catch return 0;

    corpus.populate500kRpzPolicy(&domain_trie, &ns_trie, &client_cidr, &resp_cidr);

    var hasher = std.crypto.hash.Blake3.init(.{});
    corpus.evaluateFirewallTraffic(&domain_trie, &ns_trie, &client_cidr, &resp_cidr, &hasher);

    const meta_stats = [_]u64{
        domain_trie.node_count,
        domain_trie.rule_count,
        ns_trie.node_count,
        ns_trie.rule_count,
        client_cidr.count,
        resp_cidr.count,
    };
    hasher.update(std.mem.sliceAsBytes(&meta_stats));

    var digest: [32]u8 = undefined;
    hasher.final(&digest);
    return std.mem.readInt(u64, digest[0..8], .little);
}
