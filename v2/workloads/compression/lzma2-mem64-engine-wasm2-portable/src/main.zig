const std = @import("std");
const corpus = @import("corpus.zig");
const lzma = @import("lzma_model.zig");
const lzma2 = @import("lzma2.zig");

const kMaxCompressedLen: usize = corpus.kTotalCorpusLen + 4096;

/// Static memory64 arena (addressed via 64-bit pointers on wasm64-freestanding).
/// All state is deterministically reset at the start of every `benchmark()` invocation.
const Arena = struct {
    engine: lzma2.Lzma2Engine,
    input: [corpus.kTotalCorpusLen]u8,
    compressed: [kMaxCompressedLen]u8,
    decoded: [corpus.kTotalCorpusLen]u8,
};

var g_arena: Arena = undefined;

export fn benchmark() u64 {
    // Compile-time guarantee that we are genuinely targeting 64-bit memory64 address space
    comptime {
        if (@bitSizeOf(usize) != 64) {
            @compileError("lzma2-mem64-engine requires wasm64 (memory64) 64-bit pointers");
        }
    }

    corpus.generateCorpus(&g_arena.input);
    @memset(&g_arena.decoded, 0);

    // Multi-chunk LZMA2 plan exercising:
    //  - Initial dict+state+props setup (lc=3, lp=0, pb=2)
    //  - Cross-chunk dictionary carry-over without reset
    //  - Incompressible high-entropy chunk automatic passthrough (0x02)
    //  - Mid-stream LZMA property update (lc=2, lp=1, pb=2) for 32-byte aligned binary records
    //  - Mid-stream dictionary reset (0xE0) before final mixed chunk
    const plans = [_]lzma2.ChunkPlan{
        .{ .size = corpus.kChunk0Len, .props = .{ .lc = 3, .lp = 0, .pb = 2 }, .force_dict_reset = true, .force_props_update = true },
        .{ .size = corpus.kChunk1Len, .props = .{ .lc = 3, .lp = 0, .pb = 2 }, .force_dict_reset = false, .force_props_update = false },
        .{ .size = corpus.kChunk2Len, .props = .{ .lc = 3, .lp = 0, .pb = 2 }, .force_dict_reset = false, .force_props_update = false },
        .{ .size = corpus.kChunk3Len, .props = .{ .lc = 2, .lp = 1, .pb = 2 }, .force_dict_reset = false, .force_props_update = true },
        .{ .size = corpus.kChunk4Len, .props = .{ .lc = 3, .lp = 0, .pb = 2 }, .force_dict_reset = true, .force_props_update = true },
    };

    const enc_summary = g_arena.engine.encodeStream(&g_arena.input, &plans, &g_arena.compressed) orelse {
        return 0xDEAD_0001;
    };

    // Verify we actually exercised both LZMA compressed chunks and uncompressed passthrough
    if (enc_summary.lzma_chunks < 4 or enc_summary.passthrough_chunks < 1) {
        return 0xDEAD_0002;
    }

    // Verify real compression occurred (overall stream must be meaningfully smaller than input)
    if (enc_summary.compressed_len >= corpus.kTotalCorpusLen * 3 / 4) {
        return 0xDEAD_0003;
    }

    const dec_summary = g_arena.engine.decodeStream(
        g_arena.compressed[0..enc_summary.compressed_len],
        &g_arena.decoded,
    );

    if (!dec_summary.ok or dec_summary.decoded_len != corpus.kTotalCorpusLen) {
        return 0xDEAD_0004;
    }
    if (dec_summary.lzma_chunks != enc_summary.lzma_chunks or
        dec_summary.passthrough_chunks != enc_summary.passthrough_chunks)
    {
        return 0xDEAD_0005;
    }

    // Verify 100% byte-for-byte round-trip fidelity
    if (!std.mem.eql(u8, &g_arena.input, &g_arena.decoded)) {
        return 0xDEAD_0006;
    }

    // Fold compressed stream, decoded output, and engine telemetry via std.hash.XxHash64
    var hasher = std.hash.XxHash64.init(0x4C5A_4D41_3236_3400);
    hasher.update(g_arena.compressed[0..enc_summary.compressed_len]);
    hasher.update(&g_arena.decoded);

    var meta_words = [_]u64{
        @intCast(enc_summary.compressed_len),
        enc_summary.lzma_chunks,
        enc_summary.passthrough_chunks,
        enc_summary.dict_resets,
        enc_summary.stats.literals,
        enc_summary.stats.matches,
        enc_summary.stats.reps,
        enc_summary.stats.short_reps,
        g_arena.engine.mf.total_tree_steps,
        g_arena.engine.mf.total_matches_found,
    };
    hasher.update(std.mem.sliceAsBytes(&meta_words));

    return hasher.final();
}
