const std = @import("std");
const graph_mod = @import("graph.zig");
const tensor = @import("tensor.zig");
const verify = @import("verify.zig");

/// Deterministic resettable arenas in wasm64 linear memory (100% pure & idempotent)
var heap_backing: [4 * 1024 * 1024]u8 align(16) = undefined;
var weight_slab_backing: [2 * 1024 * 1024]u8 align(64) = undefined;

inline fn fnvMix(h: u64, v: u64) u64 {
    return (h ^ v) *% 0x100000001b3;
}

fn runPipeline() !u64 {
    var fba = std.heap.FixedBufferAllocator.init(&heap_backing);
    const gpa = fba.allocator();

    // 1. Construct Hybrid Vision-Transformer ONNX computation graph
    var g = graph_mod.OnnxGraph.init(gpa, "hybrid_vit_backbone_v3");
    try g.buildHybridViTModel();

    // 2. Fold Conv+BN, run Dead-Node Elimination, Kahn Topological Sort,
    //    SIMD FP16/INT8 weight quantization, 64-byte aligned memory64 slab packing,
    //    and full ONNX ModelProto Protobuf v3 wire serialization
    var packer = tensor.WeightSlabPacker.init(gpa, &weight_slab_backing);
    var stats = graph_mod.GraphStats{};
    const proto_bytes = try g.packAndSerialize(&packer, &stats);

    // 3. Cryptographic SHA-256 over the entire serialized ONNX ModelProto binary
    var proto_sha: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(proto_bytes, &proto_sha, .{});

    // 4. Independent binary round-trip deserialization, SSA/DAG & alignment verification
    const report = try verify.verifyModelProto(gpa, proto_bytes, &packer);

    // 5. Combine all structural, cryptographic, alignment, and quantization digests
    var checksum: u64 = 0xcbf29ce484222325;
    checksum = fnvMix(checksum, @intCast(proto_bytes.len));
    checksum = fnvMix(checksum, std.mem.readInt(u64, proto_sha[0..8], .little));
    checksum = fnvMix(checksum, std.mem.readInt(u64, proto_sha[8..16], .little));
    checksum = fnvMix(checksum, std.mem.readInt(u64, proto_sha[16..24], .little));
    checksum = fnvMix(checksum, std.mem.readInt(u64, proto_sha[24..32], .little));
    checksum = fnvMix(checksum, stats.folded_bn_count);
    checksum = fnvMix(checksum, stats.dce_pruned_nodes);
    checksum = fnvMix(checksum, stats.topo_nodes);
    checksum = fnvMix(checksum, stats.packed_tensors);
    checksum = fnvMix(checksum, stats.fp16_tensors);
    checksum = fnvMix(checksum, stats.int8_tensors);
    checksum = fnvMix(checksum, stats.quant_err_hash);
    checksum = fnvMix(checksum, packer.cursor);
    checksum = fnvMix(checksum, packer.total_padding_bytes);
    checksum = fnvMix(checksum, report.node_count);
    checksum = fnvMix(checksum, report.initializer_count);
    checksum = fnvMix(checksum, report.external_tensors);
    checksum = fnvMix(checksum, report.inline_tensors);
    checksum = fnvMix(checksum, report.total_weight_bytes);
    checksum = fnvMix(checksum, report.ssa_edges_verified);
    checksum = fnvMix(checksum, report.alignment_checks_passed);
    checksum = fnvMix(checksum, report.decoded_digest);
    // Confirm 64-bit pointer width under Wasm 3.0 memory64
    checksum = fnvMix(checksum, @sizeOf(usize));
    return checksum;
}

export fn benchmark() u64 {
    return runPipeline() catch 0xDEAD_BEEF_BAD0_0001;
}
