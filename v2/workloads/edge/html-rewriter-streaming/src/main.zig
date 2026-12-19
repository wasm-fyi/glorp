const std = @import("std");
const tok = @import("tokenizer.zig");
const rew = @import("rewriter.zig");
const corpus = @import("corpus.zig");

var g_heap: [512 * 1024]u8 = undefined;

fn runDocumentChunked(
    alloc: std.mem.Allocator,
    doc: []const u8,
    chunk_size: usize,
    cfg: rew.RewriteConfig,
) !struct { hash: u64, out_len: usize, stats: rew.RewriteStats } {
    var tokenizer = tok.StreamingTokenizer.init(alloc);
    var rewriter = rew.HtmlRewriter.init(alloc, cfg);

    var pos: usize = 0;
    while (pos < doc.len) {
        const end = @min(pos + chunk_size, doc.len);
        try tokenizer.feedChunk(doc[pos..end], &rewriter);
        pos = end;
    }
    try tokenizer.finish(&rewriter);

    var hasher = std.hash.Fnv1a_64.init();
    hasher.update(rewriter.out.items);
    return .{
        .hash = hasher.final(),
        .out_len = rewriter.out.items.len,
        .stats = rewriter.stats,
    };
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_heap);
    const alloc = fba.allocator();

    const cfgs = [_]rew.RewriteConfig{
        .{
            .link_prefix = "/r?u=",
            .cdn_img_host = "https://img-cdn.edge.example",
            .csp_nonce = "n0nc3-a9f8c7e1",
            .strip_trackers = true,
        },
        .{
            .link_prefix = "https://out.edge.example/go?to=",
            .cdn_img_host = "https://assets.edge.example",
            .csp_nonce = "n0nc3-55bb3311",
            .strip_trackers = false,
        },
    };

    const docs = [_][]const u8{
        corpus.DOC_STOREFRONT,
        corpus.DOC_ARTICLE,
    };

    const chunk_sizes = [_]usize{ 3, 7, 13, 37, 128 };

    var acc = std.hash.Fnv1a_64.init();
    var buf: [32]u8 = undefined;

    for (docs) |doc| {
        for (cfgs) |cfg| {
            var baseline_hash: u64 = 0;
            var baseline_len: usize = 0;
            for (chunk_sizes, 0..) |cs, idx| {
                fba.reset();
                const res = runDocumentChunked(alloc, doc, cs, cfg) catch return 0xDEAD0001;
                if (res.stats.href_rewrites == 0 or res.stats.nonce_injects == 0 or res.stats.srcset_rewrites == 0) {
                    return 0xDEAD0002;
                }
                if (idx == 0) {
                    baseline_hash = res.hash;
                    baseline_len = res.out_len;
                } else {
                    // Chunk-boundary invariance: output MUST be bit-identical across chunk sizes!
                    if (res.hash != baseline_hash or res.out_len != baseline_len) {
                        return 0xDEAD0003;
                    }
                }
                std.mem.writeInt(u64, buf[0..8], res.hash, .little);
                std.mem.writeInt(u32, buf[8..12], @intCast(res.out_len), .little);
                std.mem.writeInt(u32, buf[12..16], res.stats.href_rewrites, .little);
                std.mem.writeInt(u32, buf[16..20], res.stats.nonce_injects, .little);
                std.mem.writeInt(u32, buf[20..24], res.stats.srcset_rewrites, .little);
                std.mem.writeInt(u32, buf[24..28], res.stats.elements_removed, .little);
                std.mem.writeInt(u32, buf[28..32], res.stats.tags_seen, .little);
                acc.update(&buf);
            }
        }
    }

    return acc.final();
}
