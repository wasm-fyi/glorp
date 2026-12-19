const std = @import("std");
const crate_io = @import("crate_io.zig");
const scene = @import("scene.zig");

/// Static memory64 arena reset on every benchmark call (100% pure & idempotent)
var arena_backing: [6 * 1024 * 1024]u8 align(16) = undefined;

inline fn fnvMix(h: u64, v: u64) u64 {
    return (h ^ v) *% 0x100000001b3;
}

fn runCratePipeline() !u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_backing);
    const gpa = fba.allocator();

    // 1. Construct OpenUSD 3D scene graph and serialize into binary .usdc v0.8.0 crate
    var writer = try crate_io.CrateWriter.init(gpa);
    try scene.buildProductionUsdScene(gpa, &writer);
    const usdc_bytes = try writer.finalize();

    // 2. Compute cryptographic SHA-256 + XxHash64 over the serialized .usdc file
    var sha: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(usdc_bytes, &sha, .{});
    const xxh = std.hash.XxHash64.hash(0x243f6a8885a308d3, usdc_bytes);

    // 3. Independently read back .usdc binary, decompress all 6 structural sections,
    //    reconstruct jump-encoded SdfPath tree, compose hierarchical Matrix4d transforms,
    //    and compute world-space mesh bounding boxes!
    const ver = try crate_io.CrateReader.readAndVerify(gpa, usdc_bytes);

    // 4. Fold all verified structural & cryptographic invariants into final u64 digest
    var checksum: u64 = 0xcbf29ce484222325;
    checksum = fnvMix(checksum, @intCast(usdc_bytes.len));
    checksum = fnvMix(checksum, xxh);
    checksum = fnvMix(checksum, std.mem.readInt(u64, sha[0..8], .little));
    checksum = fnvMix(checksum, std.mem.readInt(u64, sha[8..16], .little));
    checksum = fnvMix(checksum, ver.token_count);
    checksum = fnvMix(checksum, ver.string_count);
    checksum = fnvMix(checksum, ver.field_count);
    checksum = fnvMix(checksum, ver.fieldset_len);
    checksum = fnvMix(checksum, ver.path_count);
    checksum = fnvMix(checksum, ver.spec_count);
    checksum = fnvMix(checksum, ver.decoded_vertices);
    checksum = fnvMix(checksum, ver.decoded_indices);
    checksum = fnvMix(checksum, ver.decoded_time_samples);
    checksum = fnvMix(checksum, ver.world_bbox_hash);
    checksum = fnvMix(checksum, ver.path_tree_hash);
    checksum = fnvMix(checksum, @sizeOf(usize));
    return checksum;
}

export fn benchmark() u64 {
    return runCratePipeline() catch 0xDEAD_BEEF_BAD0_0002;
}
