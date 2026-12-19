const std = @import("std");
const decoder = @import("decoder.zig");
const encoder = @import("encoder.zig");
const passes = @import("passes.zig");
const corpus = @import("corpus.zig");

// Fixed 4 MiB scratch arena reset on every benchmark() call -> 100% pure & idempotent.
var g_heap_buf: [4 * 1024 * 1024]u8 align(16) = undefined;

fn runPipeline(alloc: std.mem.Allocator) !u64 {
    var hasher = std.hash.Wyhash.init(0x243f6a8885a308d3);
    var total_stats = passes.PassStats{};
    var total_bytes_before: u64 = 0;
    var total_bytes_after: u64 = 0;

    // 4 deterministic rounds over all 8 synthesized Wasm 2.0 modules
    var round: usize = 0;
    while (round < 4) : (round += 1) {
        var m_idx: usize = 0;
        while (m_idx < corpus.NUM_MODULES) : (m_idx += 1) {
            const raw_wasm = try corpus.synthesizeModuleBytes(alloc, m_idx);
            total_bytes_before += raw_wasm.len;

            // 1. Decode .wasm bytes into structured Binaryen-style IR
            var mod = try decoder.decodeModule(alloc, raw_wasm);

            // Evaluate unoptimized module as reference oracle
            const a0: i32 = @intCast(@as(i64, @intCast(round * 131 + m_idx * 17)) - 40);
            const a1: i32 = @intCast(@as(i64, @intCast(round * 97 + m_idx * 31)) + 19);
            const ref_out = try corpus.evalModuleFunc0(alloc, &mod, a0, a1);

            // 2. Run optimization pipeline (SIMD128 fold, vacuum, local-CSE, simplify-locals)
            var stats = passes.PassStats{};
            try passes.optimizeModule(alloc, &mod, &stats);

            total_stats.folded_scalar += stats.folded_scalar;
            total_stats.folded_simd += stats.folded_simd;
            total_stats.vacuumed_nodes += stats.vacuumed_nodes;
            total_stats.cse_hits += stats.cse_hits;
            total_stats.locals_tees += stats.locals_tees;
            total_stats.locals_removed += stats.locals_removed;

            // 3. Re-encode optimized structured IR back into compact Wasm 2.0 `.wasm` bytes
            const opt_wasm = try encoder.encodeModule(alloc, &mod);
            total_bytes_after += opt_wasm.len;

            // Verify binary strictly shrank!
            if (opt_wasm.len >= raw_wasm.len) @trap();

            // 4. Round-trip re-decode the emitted optimized `.wasm` and verify semantic equivalence!
            const redecoded = try decoder.decodeModule(alloc, opt_wasm);
            const opt_out = try corpus.evalModuleFunc0(alloc, &redecoded, a0, a1);
            if (opt_out != ref_out) @trap();

            hasher.update(opt_wasm);
            hasher.update(std.mem.asBytes(&opt_out));
        }
    }

    hasher.update(std.mem.asBytes(&total_bytes_before));
    hasher.update(std.mem.asBytes(&total_bytes_after));
    hasher.update(std.mem.asBytes(&total_stats.folded_scalar));
    hasher.update(std.mem.asBytes(&total_stats.folded_simd));
    hasher.update(std.mem.asBytes(&total_stats.vacuumed_nodes));
    hasher.update(std.mem.asBytes(&total_stats.cse_hits));
    hasher.update(std.mem.asBytes(&total_stats.locals_tees));
    hasher.update(std.mem.asBytes(&total_stats.locals_removed));
    return hasher.final();
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_heap_buf);
    return runPipeline(fba.allocator()) catch @trap();
}
