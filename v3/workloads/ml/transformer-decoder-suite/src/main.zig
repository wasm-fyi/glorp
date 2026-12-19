const std = @import("std");
const bpe = @import("bpe.zig");
const quant = @import("quant.zig");
const ops = @import("ops.zig");
const model_mod = @import("model.zig");

/// Deterministic 4 MiB arena in 64-bit linear memory, reset every benchmark() invocation.
var g_arena_buf: [4 * 1024 * 1024]u8 align(16) = undefined;

inline fn quantizeTelemetry(v: f32) i32 {
    if (!std.math.isFinite(v)) return 0;
    const scaled = std.math.clamp(v * 10000.0, -2_000_000_000.0, 2_000_000_000.0);
    return @intFromFloat(@round(scaled));
}

pub export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_arena_buf);
    const alloc = fba.allocator();

    // 1. Initialize Byte-BPE tokenizer (512 vocab) and quantized 4-layer GQA transformer
    const tokenizer = bpe.BpeTokenizer.init();
    const transformer = model_mod.TransformerModel.init(alloc, 0x7a05_f01e_d3c0_de01) catch return 0;
    var state = model_mod.TransformerState.init(alloc) catch return 0;

    var hasher = std.crypto.hash.Blake3.init(.{});
    var sample_rng = quant.Rng.init(0x5a39_1e00_b1a5_7777);

    const prompts = [_][]const u8{
        "the quantized transformer decoder uses rope attention and kv cache with simd memory",
        "wasm byte token sampling computes logits across every grouped layer vector model",
    };

    var token_buf: [model_mod.MAX_SEQ]u16 = undefined;
    var decode_buf: [512]u8 = undefined;
    var sort_items: [model_mod.VOCAB_SIZE]ops.ProbItem = undefined;

    for (prompts, 0..) |prompt, p_idx| {
        state.resetCache();

        // 2. BPE Encode prompt + verify lossless round-trip decode
        const prompt_len = tokenizer.encode(prompt, token_buf[0..48]);
        const rt_len = tokenizer.decode(token_buf[0..prompt_len], &decode_buf);
        const roundtrip_ok: u32 = if (rt_len == prompt.len and std.mem.eql(u8, decode_buf[0..rt_len], prompt)) 1 else 0;

        var meta_words = [_]u32{ @intCast(p_idx), @intCast(prompt_len), @intCast(rt_len), roundtrip_ok };
        hasher.update(std.mem.sliceAsBytes(&meta_words));
        hasher.update(std.mem.sliceAsBytes(token_buf[0..prompt_len]));

        // 3. Prefill phase: populate GQA KV-cache for all prompt positions
        var total_attn_energy: f32 = 0.0;
        var seq_len: usize = prompt_len;
        for (0..prompt_len) |pos| {
            total_attn_energy += transformer.forwardToken(&state, token_buf[pos], pos);
        }

        // 4. Autoregressive Decode phase: 16 steps of Top-P nucleus sampling
        const gen_steps: usize = 16;
        var sum_entropy: f32 = 0.0;
        var sum_nucleus: u32 = 0;

        for (0..gen_steps) |_| {
            if (seq_len >= model_mod.MAX_SEQ) break;

            // Sample next token from current logits
            const sampled = ops.sampleNucleus(
                &state.logits,
                token_buf[0..seq_len],
                0.85, // temperature
                0.85, // top-p nucleus threshold
                40,   // top-k cap
                1.12, // repetition penalty
                &sort_items,
                &sample_rng,
            );
            token_buf[seq_len] = sampled.token_id;
            sum_entropy += sampled.entropy;
            sum_nucleus += sampled.nucleus_size;

            // Feed newly generated token back into decoder with KV-cache
            total_attn_energy += transformer.forwardToken(&state, sampled.token_id, seq_len);
            seq_len += 1;
        }

        // 5. BPE-decode full generated sequence & hash final logits + telemetry
        const dec_gen_len = tokenizer.decode(token_buf[0..seq_len], &decode_buf);
        hasher.update(decode_buf[0..dec_gen_len]);
        hasher.update(std.mem.sliceAsBytes(token_buf[0..seq_len]));

        var logit_q: [32]i32 = undefined;
        for (0..32) |i| {
            logit_q[i] = quantizeTelemetry(state.logits[i * 16]);
        }
        hasher.update(std.mem.sliceAsBytes(&logit_q));

        var tel_words = [_]u32{
            @intCast(seq_len),
            sum_nucleus,
            @bitCast(quantizeTelemetry(total_attn_energy)),
            @bitCast(quantizeTelemetry(sum_entropy)),
        };
        hasher.update(std.mem.sliceAsBytes(&tel_words));
    }

    var digest: [32]u8 = undefined;
    hasher.final(&digest);
    return std.mem.readInt(u64, digest[0..8], .little);
}
