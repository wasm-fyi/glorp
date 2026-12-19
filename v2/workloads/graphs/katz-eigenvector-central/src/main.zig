const std = @import("std");
const network = @import("network.zig");
const centrality = @import("centrality.zig");

var scratch_buf: [256 * 1024]u8 align(16) = undefined;

fn mix64(h: u64, v: u64) u64 {
    var buf: [16]u8 = undefined;
    std.mem.writeInt(u64, buf[0..8], h, .little);
    std.mem.writeInt(u64, buf[8..16], v, .little);
    return std.hash.Wyhash.hash(0x517CC1B727220A95, &buf);
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&scratch_buf);
    const alloc = fba.allocator();

    var acc: u64 = 0x1469598103934665;

    const nets = [3]network.SocialNetwork{
        network.genScaleFreeSocial(256, 0xCAFE0001, alloc),
        network.genSmallWorldSocial(320, 0xCAFE0002, alloc),
        network.genMultiClubSocial(12, 20, 0xCAFE0003, alloc),
    };

    for (nets) |net| {
        const res = centrality.analyzeNetwork(&net);
        acc = mix64(acc, res.vector_hash);
        acc = mix64(acc, res.eig_iters);
        acc = mix64(acc, res.katz_iters);
        acc = mix64(acc, res.bon_pos_iters);
        acc = mix64(acc, res.bon_neg_iters);
    }

    return acc;
}
