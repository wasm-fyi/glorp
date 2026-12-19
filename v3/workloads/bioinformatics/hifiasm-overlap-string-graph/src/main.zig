//! Diploid PacBio HiFi genome assembly string-graph builder in Wasm 3.0 memory64:
//!   1. Diploid HiFi read synthesis (maternal + paternal heterozygous bubble islands + spurs)
//!   2. Canonical (w, k)-minimizer indexing & Relaxed-SIMD Phred-weighted overlap verification
//!   3. Skew-symmetric bidirected overlap string graph construction
//!   4. Myers (2005) linear-time transitive edge reduction + tip trimming
//!   5. Ultrabubble / diploid bubble-pair phasing + micro-bubble popping
//!   6. Maximal non-branching unitig walk extraction, consensus sequence reconstruction & N50/L50

const std = @import("std");
const hifi = @import("hifi_reads.zig");
const ovl = @import("overlap.zig");
const sg = @import("string_graph.zig");
const myers = @import("myers_reduce.zig");
const bubble = @import("bubble_phase.zig");
const unitig = @import("unitig.zig");

/// Deterministic 6 MiB static arena in 64-bit linear memory, reset every call for 100% idempotency.
var g_arena_buf: [6 * 1024 * 1024]u8 align(16) = undefined;

inline fn quantizeScore(v: f32) i32 {
    if (!std.math.isFinite(v)) return 0;
    const clamped = std.math.clamp(v * 1000.0, -2_000_000_000.0, 2_000_000_000.0);
    return @intFromFloat(@round(clamped));
}

pub export fn benchmark() u64 {
    // Bulk-memory reset of arena prefix + FixedBufferAllocator init
    var fba = std.heap.FixedBufferAllocator.init(&g_arena_buf);
    const alloc = fba.allocator();

    // Stage 1: Generate diploid HiFi read dataset
    const read_set = hifi.generateDiploidHiFiReads(alloc) catch unreachable;

    // Stage 2: Minimizer-seeded all-vs-all bidirected overlap discovery & Relaxed-SIMD verification
    const ovl_res = ovl.computeAllVsAllOverlaps(alloc, &read_set) catch unreachable;

    // Stage 3: Build skew-symmetric bidirected string graph in memory64
    var graph = sg.buildStringGraph(alloc, &read_set, &ovl_res) catch unreachable;

    // Stage 4: Myers (2005) linear-time transitive edge reduction + dead-end tip trimming
    const red_stats = myers.applyMyersTransitiveReduction(alloc, &graph) catch unreachable;

    // Stage 5: Diploid ultrabubble detection, bubble-pair phasing & micro-bubble popping
    const phase_stats = bubble.detectAndPhaseBubbles(alloc, &read_set, &graph) catch unreachable;

    // Stage 6: Maximal non-branching unitig walk extraction & consensus sequence assembly
    const asm_summary = unitig.extractUnitigs(alloc, &read_set, &graph) catch unreachable;

    // Enforce core assembly invariants: transitive reduction fired and unitigs were assembled
    if (red_stats.transitive_removed == 0 or asm_summary.unitigs.len == 0 or asm_summary.total_bp < 4000) {
        unreachable;
    }

    // Fold complete telemetry, bubble phasing assignments, and reconstructed unitig DNA into Blake3
    var hasher = std.crypto.hash.Blake3.init(.{});

    const header_words = [_]u32{
        ovl_res.seeds_indexed,
        ovl_res.candidates_scored,
        ovl_res.contained_count,
        graph.initial_edge_count,
        red_stats.edges_before,
        red_stats.transitive_removed,
        red_stats.tips_trimmed,
        red_stats.edges_after,
        phase_stats.bubbles_detected,
        phase_stats.micro_bubbles_popped,
        phase_stats.phased_pairs,
        @bitCast(quantizeScore(phase_stats.cumulative_phase_score)),
        @intCast(asm_summary.unitigs.len),
        asm_summary.max_unitig_bp,
        asm_summary.n50,
        asm_summary.l50,
        @intCast(asm_summary.total_bp & 0xFFFFFFFF),
    };
    hasher.update(std.mem.sliceAsBytes(&header_words));

    for (phase_stats.bubbles) |b| {
        const b_words = [_]u32{
            b.source,
            b.sink,
            b.len_a,
            b.len_b,
            (@as(u32, b.hops_a) << 16) | (@as(u32, b.hops_b) << 8) | b.assigned_phase,
            @bitCast(quantizeScore(b.phase_score)),
        };
        hasher.update(std.mem.sliceAsBytes(&b_words));
    }

    for (asm_summary.unitigs) |utg| {
        const u_words = [_]u32{
            utg.start_vertex,
            utg.end_vertex,
            utg.num_reads,
            @intCast(utg.seq.len),
        };
        hasher.update(std.mem.sliceAsBytes(&u_words));
        hasher.update(utg.seq);
    }

    var digest: [32]u8 = undefined;
    hasher.final(&digest);
    return std.mem.readInt(u64, digest[0..8], .little);
}
