module transformer;

import core.simd;
import math_simd;

@nogc nothrow:

enum uint VOCAB_SIZE = 512;
enum ushort CLS_ID = 1;
enum ushort SEP_ID = 2;
enum ushort PAD_ID = 0;

enum uint SEQ_LEN = 48;
enum uint D_MODEL = 64;
enum uint N_HEADS = 4;
enum uint D_HEAD = 16; // D_MODEL / N_HEADS
enum uint D_FF = 256;
enum uint N_LAYERS = 2;

struct EncoderLayerWeights {
    float[3 * D_MODEL * D_MODEL] wqkv;
    float[3 * D_MODEL] bqkv;
    float[D_MODEL * D_MODEL] wo;
    float[D_MODEL] bo;
    float[D_MODEL] ln1_gamma;
    float[D_MODEL] ln1_beta;

    float[D_FF * D_MODEL] w1;
    float[D_FF] b1;
    float[D_MODEL * D_FF] w2;
    float[D_MODEL] b2;
    float[D_MODEL] ln2_gamma;
    float[D_MODEL] ln2_beta;
}

struct CrossEncoderModel {
    float[VOCAB_SIZE * D_MODEL] tok_emb;
    float[2 * D_MODEL] seg_emb;
    float[SEQ_LEN * D_MODEL] pos_emb;
    float[D_MODEL] emb_ln_gamma;
    float[D_MODEL] emb_ln_beta;
    EncoderLayerWeights[N_LAYERS] layers;
    float[D_MODEL * D_MODEL] pool_w;
    float[D_MODEL] pool_b;
    float[D_MODEL] cls_w;
    float cls_b;
}

struct CrossEncoderWorkspace {
    float[SEQ_LEN * D_MODEL] hidden;
    float[SEQ_LEN * D_MODEL] residual;
    float[SEQ_LEN * 3 * D_MODEL] qkv;
    float[SEQ_LEN * D_MODEL] attn_out;
    float[SEQ_LEN * SEQ_LEN] attn_probs;
    float[SEQ_LEN * D_FF] ffn_mid;
    float[D_MODEL] pool_vec;
}

struct PairOutput {
    float logit;
    float prob;
    float[D_MODEL] cls_vec;
}

private ulong splitmix64(ulong* state) {
    ulong z = (*state += 0x9e3779b97f4a7c15UL);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

private void fillXavier(float* dst, uint rows, uint cols, float scale, ulong* rng) {
    uint n = rows * cols;
    for (uint i = 0; i < n; i++) {
        ulong z = splitmix64(rng);
        short sv = cast(short)((z >> 48) & 0xFFFF);
        dst[i] = (cast(float)sv / 32768.0f) * scale;
    }
}

void initCrossEncoderModel(CrossEncoderModel* m, ulong seed) {
    ulong rng = seed;

    // 1. Token embeddings with topic subspace structure so identical/synonym tokens align
    fillXavier(m.tok_emb.ptr, VOCAB_SIZE, D_MODEL, 0.35f, &rng);
    for (uint v = 0; v < VOCAB_SIZE; v++) {
        uint topic = v % 16;
        for (uint k = 0; k < 4; k++) {
            m.tok_emb[v * D_MODEL + topic * 4 + k] += (k % 2 == 0 ? 0.85f : -0.65f);
        }
    }

    // 2. Segment embeddings (0 = query, 1 = document)
    fillXavier(m.seg_emb.ptr, 2, D_MODEL, 0.15f, &rng);

    // 3. Sinusoidal positional embeddings
    for (uint pos = 0; pos < SEQ_LEN; pos++) {
        for (uint i = 0; i < D_MODEL; i += 2) {
            float freq = 1.0f / (1.0f + cast(float)(i * i) * 0.25f);
            float ang = cast(float)pos * freq;
            m.pos_emb[pos * D_MODEL + i] = 0.20f * sinf(ang);
            m.pos_emb[pos * D_MODEL + i + 1] = 0.20f * cosf(ang);
        }
    }

    for (uint d = 0; d < D_MODEL; d++) {
        m.emb_ln_gamma[d] = 1.0f;
        m.emb_ln_beta[d] = 0.0f;
    }

    // 4. Transformer encoder layers
    for (uint l = 0; l < N_LAYERS; l++) {
        EncoderLayerWeights* lw = &m.layers[l];
        fillXavier(lw.wqkv.ptr, 3 * D_MODEL, D_MODEL, 0.16f, &rng);
        // Bias Q and K diagonals slightly toward identity so token-overlap cross-attention is sharp
        for (uint d = 0; d < D_MODEL; d++) {
            lw.wqkv[(0 * D_MODEL + d) * D_MODEL + d] += 0.45f; // Q diag
            lw.wqkv[(1 * D_MODEL + d) * D_MODEL + d] += 0.45f; // K diag
            lw.wqkv[(2 * D_MODEL + d) * D_MODEL + d] += 0.30f; // V diag
        }
        for (uint i = 0; i < 3 * D_MODEL; i++) lw.bqkv[i] = 0.0f;

        fillXavier(lw.wo.ptr, D_MODEL, D_MODEL, 0.14f, &rng);
        for (uint d = 0; d < D_MODEL; d++) {
            lw.bo[d] = 0.0f;
            lw.ln1_gamma[d] = 1.0f;
            lw.ln1_beta[d] = 0.0f;
            lw.ln2_gamma[d] = 1.0f;
            lw.ln2_beta[d] = 0.0f;
        }

        fillXavier(lw.w1.ptr, D_FF, D_MODEL, 0.14f, &rng);
        for (uint i = 0; i < D_FF; i++) lw.b1[i] = 0.0f;
        fillXavier(lw.w2.ptr, D_MODEL, D_FF, 0.10f, &rng);
        for (uint i = 0; i < D_MODEL; i++) lw.b2[i] = 0.0f;
    }

    // 5. Pooler & classification score head
    fillXavier(m.pool_w.ptr, D_MODEL, D_MODEL, 0.18f, &rng);
    for (uint d = 0; d < D_MODEL; d++) {
        m.pool_w[d * D_MODEL + d] += 0.35f;
        m.pool_b[d] = 0.0f;
        m.cls_w[d] = (d % 2 == 0 ? 0.22f : -0.18f);
    }
    m.cls_b = -0.10f;
}

PairOutput scorePair(
    const(CrossEncoderModel)* m,
    CrossEncoderWorkspace* ws,
    const(ushort)* tokens,
    const(ubyte)* segIds,
    const(ubyte)* attnMask,
    uint seqLen
) {
    // 1. Embedding lookup + Segment + Positional + LayerNorm
    for (uint t = 0; t < seqLen; t++) {
        uint tok = tokens[t] % VOCAB_SIZE;
        uint seg = segIds[t] & 1;
        const(float)* te = m.tok_emb.ptr + tok * D_MODEL;
        const(float)* se = m.seg_emb.ptr + seg * D_MODEL;
        const(float)* pe = m.pos_emb.ptr + t * D_MODEL;
        float* dst = ws.hidden.ptr + t * D_MODEL;

        for (uint d = 0; d < D_MODEL; d += 4) {
            float4 vt = *cast(const(float4)*)(te + d);
            float4 vs = *cast(const(float4)*)(se + d);
            float4 vp = *cast(const(float4)*)(pe + d);
            *cast(float4*)(dst + d) = vt + vs + vp;
        }
    }
    layerNormSeqSimd(ws.hidden.ptr, m.emb_ln_gamma.ptr, m.emb_ln_beta.ptr, seqLen, D_MODEL);

    // 2. 2-Layer Transformer Encoder (Post-LN BERT/MiniLM style)
    float invSqrtDh = 1.0f / sqrtf(cast(float)D_HEAD);
    for (uint l = 0; l < N_LAYERS; l++) {
        const(EncoderLayerWeights)* lw = &m.layers[l];

        // Save residual
        for (uint i = 0; i < seqLen * D_MODEL; i += 4) {
            *cast(float4*)(ws.residual.ptr + i) = *cast(const(float4)*)(ws.hidden.ptr + i);
        }

        // QKV projection: [seqLen, 3 * D_MODEL]
        linearBatchSimd(ws.hidden.ptr, lw.wqkv.ptr, lw.bqkv.ptr, ws.qkv.ptr, seqLen, D_MODEL, 3 * D_MODEL);

        // Multi-head full bidirectional cross-token attention
        for (uint h = 0; h < N_HEADS; h++) {
            uint hOff = h * D_HEAD;

            for (uint i = 0; i < seqLen; i++) {
                const(float)* qi = ws.qkv.ptr + i * (3 * D_MODEL) + hOff;
                float* row = ws.attn_probs.ptr + i * seqLen;

                for (uint j = 0; j < seqLen; j++) {
                    if (attnMask[j] == 0) {
                        row[j] = -1e30f;
                    } else {
                        const(float)* kj = ws.qkv.ptr + j * (3 * D_MODEL) + D_MODEL + hOff;
                        row[j] = dotSimd4(qi, kj, D_HEAD) * invSqrtDh;
                    }
                }
                softmaxRow(row, seqLen);

                float* outHead = ws.attn_out.ptr + i * D_MODEL + hOff;
                for (uint d = 0; d < D_HEAD; d += 4) {
                    *cast(float4*)(outHead + d) = splat4(0.0f);
                }

                for (uint j = 0; j < seqLen; j++) {
                    float p = row[j];
                    if (p <= 1e-8f) continue;
                    float4 vp = splat4(p);
                    const(float)* vj = ws.qkv.ptr + j * (3 * D_MODEL) + 2 * D_MODEL + hOff;
                    for (uint d = 0; d < D_HEAD; d += 4) {
                        float4 cur = *cast(const(float4)*)(outHead + d);
                        float4 vval = *cast(const(float4)*)(vj + d);
                        *cast(float4*)(outHead + d) = cur + vp * vval;
                    }
                }
            }
        }

        // Output projection + residual + LN1
        linearBatchSimd(ws.attn_out.ptr, lw.wo.ptr, lw.bo.ptr, ws.hidden.ptr, seqLen, D_MODEL, D_MODEL);
        for (uint i = 0; i < seqLen * D_MODEL; i += 4) {
            float4 vh = *cast(const(float4)*)(ws.hidden.ptr + i);
            float4 vr = *cast(const(float4)*)(ws.residual.ptr + i);
            *cast(float4*)(ws.hidden.ptr + i) = vh + vr;
        }
        layerNormSeqSimd(ws.hidden.ptr, lw.ln1_gamma.ptr, lw.ln1_beta.ptr, seqLen, D_MODEL);

        // Save residual for FFN
        for (uint i = 0; i < seqLen * D_MODEL; i += 4) {
            *cast(float4*)(ws.residual.ptr + i) = *cast(const(float4)*)(ws.hidden.ptr + i);
        }

        // FFN: D_MODEL -> D_FF (GELU) -> D_MODEL
        linearBatchSimd(ws.hidden.ptr, lw.w1.ptr, lw.b1.ptr, ws.ffn_mid.ptr, seqLen, D_MODEL, D_FF);
        geluInplace(ws.ffn_mid.ptr, seqLen * D_FF);
        linearBatchSimd(ws.ffn_mid.ptr, lw.w2.ptr, lw.b2.ptr, ws.hidden.ptr, seqLen, D_FF, D_MODEL);

        for (uint i = 0; i < seqLen * D_MODEL; i += 4) {
            float4 vh = *cast(const(float4)*)(ws.hidden.ptr + i);
            float4 vr = *cast(const(float4)*)(ws.residual.ptr + i);
            *cast(float4*)(ws.hidden.ptr + i) = vh + vr;
        }
        layerNormSeqSimd(ws.hidden.ptr, lw.ln2_gamma.ptr, lw.ln2_beta.ptr, seqLen, D_MODEL);
    }

    // 3. [CLS] pooler: tanh(W_p * h[0] + b_p) + linear score head
    PairOutput outRes;
    linearBatchSimd(ws.hidden.ptr, m.pool_w.ptr, m.pool_b.ptr, ws.pool_vec.ptr, 1, D_MODEL, D_MODEL);
    for (uint d = 0; d < D_MODEL; d++) {
        float pv = tanhDet(ws.pool_vec[d]);
        ws.pool_vec[d] = pv;
        outRes.cls_vec[d] = pv;
    }

    float logit = dotSimd4(ws.pool_vec.ptr, m.cls_w.ptr, D_MODEL) + m.cls_b;
    outRes.logit = logit;
    outRes.prob = sigmoidDet(logit);
    return outRes;
}
