const std = @import("std");
const graph = @import("graph.zig");
const karger_stein = @import("karger_stein.zig");
const stoer_wagner = @import("stoer_wagner.zig");

// Fixed 1 MiB scratch arena reset on every benchmark() call -> 100% pure & idempotent.
var scratch_mem: [1024 * 1024]u8 align(16) = undefined;

fn hashMix(h: u64, val: u64) u64 {
    var buf: [16]u8 = undefined;
    std.mem.writeInt(u64, buf[0..8], h, .little);
    std.mem.writeInt(u64, buf[8..16], val, .little);
    return std.hash.Wyhash.hash(0x9E3779B97F4A7C15, &buf);
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&scratch_mem);
    const alloc = fba.allocator();

    var checksum: u64 = 0xCBF29CE484222325;

    // 1. Two-clique barbell (40 nodes, planted min-cut = 4)
    const g1 = graph.genTwoCliqueBarbell(20, 20, 4, 0xA11CE001);
    const exact1 = stoer_wagner.stoerWagnerExact(&g1);
    const ks1 = karger_stein.runKargerStein(&g1, 6, 0x51A7E001, alloc);
    if (ks1.min_cut != exact1 or exact1 != 4) return 0xDEAD0001;
    checksum = hashMix(checksum, ks1.min_cut);
    checksum = hashMix(checksum, ks1.contractions);
    checksum = hashMix(checksum, ks1.leaf_evals);

    // 2. Three-cluster SBM (48 nodes, planted min-cut = 4)
    const g2 = graph.genThreeClusterSbm(16, 0xB0B50002);
    const exact2 = stoer_wagner.stoerWagnerExact(&g2);
    const ks2 = karger_stein.runKargerStein(&g2, 8, 0x51A7E002, alloc);
    if (ks2.min_cut != exact2 or exact2 != 4) return 0xDEAD0002;
    checksum = hashMix(checksum, ks2.min_cut);
    checksum = hashMix(checksum, ks2.contractions);
    checksum = hashMix(checksum, ks2.leaf_evals);

    // 3. Weighted 7x7 2D grid (49 nodes)
    const g3 = graph.genWeightedGrid(7, 7, 0xC0FF0003);
    const exact3 = stoer_wagner.stoerWagnerExact(&g3);
    const ks3 = karger_stein.runKargerStein(&g3, 10, 0x51A7E003, alloc);
    if (ks3.min_cut != exact3) return 0xDEAD0003;
    checksum = hashMix(checksum, ks3.min_cut);
    checksum = hashMix(checksum, ks3.contractions);
    checksum = hashMix(checksum, ks3.leaf_evals);

    // 4. 64-node dense core with planted 5-weight ear cut
    const g4 = graph.genPlantedEarCut(64, 6, 0xD00D0004);
    const exact4 = stoer_wagner.stoerWagnerExact(&g4);
    const ks4 = karger_stein.runKargerStein(&g4, 8, 0x51A7E004, alloc);
    if (ks4.min_cut != exact4 or exact4 != 5) return 0xDEAD0004;
    checksum = hashMix(checksum, ks4.min_cut);
    checksum = hashMix(checksum, ks4.contractions);
    checksum = hashMix(checksum, ks4.leaf_evals);

    return checksum;
}
