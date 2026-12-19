const std = @import("std");
const quant = @import("quant.zig");
const ops = @import("ops.zig");
const bpe = @import("bpe.zig");

pub const N_LAYERS: usize = 4;
pub const D_MODEL: usize = 192;
pub const N_HEADS: usize = 6;
pub const N_KV_HEADS: usize = 2;
pub const GQA_RATIO: usize = N_HEADS / N_KV_HEADS; // 3 query heads per KV head
pub const HEAD_DIM: usize = D_MODEL / N_HEADS; // 32
pub const KV_DIM: usize = N_KV_HEADS * HEAD_DIM; // 64
pub const D_FF: usize = 512;
pub const VOCAB_SIZE: usize = bpe.VOCAB_SIZE; // 512
pub const MAX_SEQ: usize = 80;

pub const LayerWeights = struct {
    attn_norm: []f32,
    wq: quant.Q8Matrix, // [D_MODEL x D_MODEL]
    wk: quant.Q8Matrix, // [KV_DIM  x D_MODEL]
    wv: quant.Q8Matrix, // [KV_DIM  x D_MODEL]
    wo: quant.Q8Matrix, // [D_MODEL x D_MODEL]

    ffn_norm: []f32,
    w_gate: quant.Q4Matrix, // [D_FF    x D_MODEL]
    w_up: quant.Q4Matrix,   // [D_FF    x D_MODEL]
    w_down: quant.Q4Matrix, // [D_MODEL x D_FF]
};

pub const TransformerState = struct {
    x: [D_MODEL]f32,
    xb: [D_MODEL]f32,
    xb2: [D_MODEL]f32,
    q: [D_MODEL]f32,
    k: [KV_DIM]f32,
    v: [KV_DIM]f32,
    att_scores: [MAX_SEQ]f32,
    ff_gate: [D_FF]f32,
    ff_up: [D_FF]f32,
    ff_hid: [D_FF]f32,
    x_q8_scratch: [D_MODEL]i8,
    logits: [VOCAB_SIZE]f32,

    /// GQA KV-Cache in 64-bit linear memory: [N_LAYERS][MAX_SEQ][KV_DIM]
    k_cache: []f32,
    v_cache: []f32,

    pub fn init(alloc: std.mem.Allocator) !TransformerState {
        const cache_elems = N_LAYERS * MAX_SEQ * KV_DIM;
        const k_cache = try alloc.alloc(f32, cache_elems);
        const v_cache = try alloc.alloc(f32, cache_elems);
        @memset(k_cache, 0.0);
        @memset(v_cache, 0.0);
        return .{
            .x = @splat(0.0),
            .xb = @splat(0.0),
            .xb2 = @splat(0.0),
            .q = @splat(0.0),
            .k = @splat(0.0),
            .v = @splat(0.0),
            .att_scores = @splat(0.0),
            .ff_gate = @splat(0.0),
            .ff_up = @splat(0.0),
            .ff_hid = @splat(0.0),
            .x_q8_scratch = @splat(0),
            .logits = @splat(0.0),
            .k_cache = k_cache,
            .v_cache = v_cache,
        };
    }

    pub fn resetCache(self: *TransformerState) void {
        @memset(self.k_cache, 0.0);
        @memset(self.v_cache, 0.0);
    }
};

pub const TransformerModel = struct {
    tok_emb: quant.Q8Matrix, // [VOCAB_SIZE x D_MODEL]
    layers: [N_LAYERS]LayerWeights,
    final_norm: []f32,
    lm_head: quant.Q8Matrix, // [VOCAB_SIZE x D_MODEL]
    rope: ops.RopeTable,

    pub fn init(alloc: std.mem.Allocator, seed: u64) !TransformerModel {
        var rng = quant.Rng.init(seed);
        const tok_emb = try quant.Q8Matrix.initRandom(alloc, VOCAB_SIZE, D_MODEL, &rng, 0.9);
        var layers: [N_LAYERS]LayerWeights = undefined;

        for (0..N_LAYERS) |l| {
            const attn_norm = try alloc.alloc(f32, D_MODEL);
            const ffn_norm = try alloc.alloc(f32, D_MODEL);
            for (0..D_MODEL) |i| {
                attn_norm[i] = 0.92 + 0.16 * rng.nextF32Unit();
                ffn_norm[i] = 0.92 + 0.16 * rng.nextF32Unit();
            }
            layers[l] = .{
                .attn_norm = attn_norm,
                .wq = try quant.Q8Matrix.initRandom(alloc, D_MODEL, D_MODEL, &rng, 0.85),
                .wk = try quant.Q8Matrix.initRandom(alloc, KV_DIM, D_MODEL, &rng, 0.85),
                .wv = try quant.Q8Matrix.initRandom(alloc, KV_DIM, D_MODEL, &rng, 0.85),
                .wo = try quant.Q8Matrix.initRandom(alloc, D_MODEL, D_MODEL, &rng, 0.70),
                .ffn_norm = ffn_norm,
                .w_gate = try quant.Q4Matrix.initRandom(alloc, D_FF, D_MODEL, &rng, 0.85),
                .w_up = try quant.Q4Matrix.initRandom(alloc, D_FF, D_MODEL, &rng, 0.85),
                .w_down = try quant.Q4Matrix.initRandom(alloc, D_MODEL, D_FF, &rng, 0.65),
            };
        }

        const final_norm = try alloc.alloc(f32, D_MODEL);
        for (0..D_MODEL) |i| {
            final_norm[i] = 0.95 + 0.10 * rng.nextF32Unit();
        }
        const lm_head = try quant.Q8Matrix.initRandom(alloc, VOCAB_SIZE, D_MODEL, &rng, 1.15);
        const rope = try ops.RopeTable.init(alloc, MAX_SEQ, HEAD_DIM, 10000.0);

        return .{
            .tok_emb = tok_emb,
            .layers = layers,
            .final_norm = final_norm,
            .lm_head = lm_head,
            .rope = rope,
        };
    }

    /// Forward pass for a single token at sequence position `pos`.
    /// Dispatches through all decoder layers via Wasm 3.0 tail-call recursion.
    pub fn forwardToken(self: *const TransformerModel, st: *TransformerState, token: u16, pos: usize) f32 {
        // 1. Dequantize token embedding row into st.x
        const row_idx: usize = @min(@as(usize, token), VOCAB_SIZE - 1);
        const scale = self.tok_emb.scales[row_idx];
        const emb_row = self.tok_emb.data[row_idx * D_MODEL ..][0..D_MODEL];
        for (0..D_MODEL) |i| {
            st.x[i] = @as(f32, @floatFromInt(emb_row[i])) * scale;
        }

        // 2. Run all N_LAYERS via tail-call chain
        const attn_energy = forwardLayerTail(self, st, 0, pos, 0.0);

        // 3. Final RMSNorm + LM Head Q8 projection
        ops.rmsNorm(&st.xb, &st.x, self.final_norm, 1e-5);
        self.lm_head.matvec(&st.xb, &st.logits, &st.x_q8_scratch);
        return attn_energy;
    }
};

/// Tail-recursive decoder layer execution emitting Wasm 3.0 `return_call`.
fn forwardLayerTail(
    model: *const TransformerModel,
    st: *TransformerState,
    layer_idx: usize,
    pos: usize,
    acc_energy: f32,
) f32 {
    if (layer_idx >= N_LAYERS) {
        return acc_energy;
    }

    const lw = &model.layers[layer_idx];

    // 1. Pre-attention RMSNorm
    ops.rmsNorm(&st.xb, &st.x, lw.attn_norm, 1e-5);

    // 2. Q8 projections for Q, K, V
    lw.wq.matvec(&st.xb, &st.q, &st.x_q8_scratch);
    lw.wk.matvec(&st.xb, &st.k, &st.x_q8_scratch);
    lw.wv.matvec(&st.xb, &st.v, &st.x_q8_scratch);

    // 3. Rotary Positional Embeddings (RoPE) on Q heads & K KV-heads
    for (0..N_HEADS) |h| {
        model.rope.applyHead(st.q[h * HEAD_DIM ..][0..HEAD_DIM], pos);
    }
    for (0..N_KV_HEADS) |kh| {
        model.rope.applyHead(st.k[kh * HEAD_DIM ..][0..HEAD_DIM], pos);
    }

    // 4. Write K and V into this layer's KV-Cache slot at `pos`
    const layer_off = layer_idx * MAX_SEQ * KV_DIM;
    const slot_off = layer_off + pos * KV_DIM;
    @memcpy(st.k_cache[slot_off..][0..KV_DIM], &st.k);
    @memcpy(st.v_cache[slot_off..][0..KV_DIM], &st.v);

    // 5. Grouped-Query Attention (GQA: 6 Q heads sharing 2 KV heads)
    const inv_sqrt_hd: f32 = 1.0 / @sqrt(@as(f32, @floatFromInt(HEAD_DIM)));
    var layer_attn_energy: f32 = 0.0;

    for (0..N_HEADS) |h| {
        const kv_h = h / GQA_RATIO;
        const q_head = st.q[h * HEAD_DIM ..][0..HEAD_DIM];
        const scores = st.att_scores[0 .. pos + 1];

        for (0 .. pos + 1) |t| {
            const k_off = layer_off + t * KV_DIM + kv_h * HEAD_DIM;
            const k_head = st.k_cache[k_off..][0..HEAD_DIM];
            scores[t] = ops.dotF32(q_head, k_head) * inv_sqrt_hd;
        }
        ops.softmaxInPlace(scores);

        const out_head = st.xb[h * HEAD_DIM ..][0..HEAD_DIM];
        @memset(out_head, 0.0);
        for (0 .. pos + 1) |t| {
            const w = scores[t];
            layer_attn_energy += w * w;
            const v_off = layer_off + t * KV_DIM + kv_h * HEAD_DIM;
            const v_head = st.v_cache[v_off..][0..HEAD_DIM];
            ops.axpyF32(out_head, v_head, w);
        }
    }

    // 6. Output projection (Q8) + Residual connection
    lw.wo.matvec(&st.xb, &st.xb2, &st.x_q8_scratch);
    ops.axpyF32(&st.x, &st.xb2, 1.0);

    // 7. Pre-FFN RMSNorm + Q4_0 SwiGLU FFN
    ops.rmsNorm(&st.xb, &st.x, lw.ffn_norm, 1e-5);
    lw.w_gate.matvec(&st.xb, &st.ff_gate);
    lw.w_up.matvec(&st.xb, &st.ff_up);
    ops.swigluInPlace(&st.ff_hid, &st.ff_gate, &st.ff_up);
    lw.w_down.matvec(&st.ff_hid, &st.xb2);
    ops.axpyF32(&st.x, &st.xb2, 1.0);

    return @call(.always_tail, forwardLayerTail, .{
        model,
        st,
        layer_idx + 1,
        pos,
        acc_energy + layer_attn_energy,
    });
}
