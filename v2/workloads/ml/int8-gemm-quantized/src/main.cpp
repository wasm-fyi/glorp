#include "quant.hpp"

namespace {

constexpr int32_t BATCH = 32;
constexpr int32_t NUM_BATCHES = 6;
constexpr int32_t D0 = 64;
constexpr int32_t D1 = 96;
constexpr int32_t D2 = 64;
constexpr int32_t D3 = 32;

// 16-byte aligned static tensors (no heap allocation, zero imports)
alignas(16) int8_t  W1[D1 * D0];
alignas(16) int32_t B1[D1];
alignas(16) int8_t  W2[D2 * D1];
alignas(16) int32_t B2[D2];
alignas(16) int8_t  W3[D3 * D2];
alignas(16) int32_t B3[D3];

alignas(16) int8_t X_in[BATCH * D0];
alignas(16) int8_t H1[BATCH * D1];
alignas(16) int8_t H2[BATCH * D2];
alignas(16) int8_t H2_res[BATCH * D2];
alignas(16) int8_t Logits[BATCH * D3];

void init_weights(ml::XorShift32& rng) {
    for (int32_t i = 0; i < D1 * D0; ++i) W1[i] = rng.next_i8_range(-48, 48);
    for (int32_t i = 0; i < D1; ++i) B1[i] = static_cast<int32_t>(rng.next_i8_range(-64, 64)) * 16;

    for (int32_t i = 0; i < D2 * D1; ++i) W2[i] = rng.next_i8_range(-44, 44);
    for (int32_t i = 0; i < D2; ++i) B2[i] = static_cast<int32_t>(rng.next_i8_range(-64, 64)) * 16;

    for (int32_t i = 0; i < D3 * D2; ++i) W3[i] = rng.next_i8_range(-52, 52);
    for (int32_t i = 0; i < D3; ++i) B3[i] = static_cast<int32_t>(rng.next_i8_range(-32, 32)) * 8;
}

void synthesize_batch(int32_t batch_idx, ml::XorShift32& rng) {
    // Deterministic structured + noisy feature embeddings simulating quantized sensor/token features
    for (int32_t b = 0; b < BATCH; ++b) {
        int32_t cls_pattern = (batch_idx * 7 + b * 3) & 15;
        for (int32_t d = 0; d < D0; ++d) {
            int32_t signal = (((d + cls_pattern) & 7) - 3) * 14;
            int32_t noise = rng.next_i8_range(-20, 20);
            int32_t v = signal + noise;
            if (v < -127) v = -127;
            if (v > 127) v = 127;
            X_in[b * D0 + d] = static_cast<int8_t>(v);
        }
    }
}

} // namespace

extern "C" __attribute__((export_name("benchmark"))) uint32_t benchmark() {
    // Re-seed every call for strict purity & idempotency
    ml::XorShift32 weight_rng(0x5EED1234u);
    init_weights(weight_rng);

    const ml::QuantParams qp1 { 173, 15, 0, 0, 96 };      // ReLU6 quantized [0, 96]
    const ml::QuantParams qp2 { 157, 15, 0, 0, 96 };      // ReLU6 quantized [0, 96]
    const ml::QuantParams qp3 { 191, 15, -4, -128, 127 }; // Linear logits [-128, 127]

    ml::XorShift32 data_rng(0xBADC0FFEu);
    uint32_t hash = 2166136261u;

    for (int32_t bi = 0; bi < NUM_BATCHES; ++bi) {
        synthesize_batch(bi, data_rng);

        // Layer 1: [BATCH x 64] * [96 x 64]^T -> [BATCH x 96] + ReLU6
        ml::qgemm_int8(X_in, W1, B1, H1, BATCH, D1, D0, qp1);

        // Layer 2: [BATCH x 96] * [64 x 96]^T -> [BATCH x 64] + ReLU6
        ml::qgemm_int8(H1, W2, B2, H2, BATCH, D2, D1, qp2);

        // Residual skip connection (D0 == D2 == 64) + ReLU6
        ml::qresidual_add_relu6(X_in, H2, H2_res, BATCH * D2, 0, 96);

        // Layer 3: [BATCH x 64] * [32 x 64]^T -> [BATCH x 32] linear logits
        ml::qgemm_int8(H2_res, W3, B3, Logits, BATCH, D3, D2, qp3);

        // Accumulate checksum over logits, argmax predictions, and top-2 margin
        for (int32_t b = 0; b < BATCH; ++b) {
            const int8_t* row = Logits + b * D3;
            int32_t best_val = -129;
            int32_t second_val = -129;
            uint32_t best_idx = 0;
            int32_t sum_logits = 0;

            for (int32_t c = 0; c < D3; ++c) {
                int32_t v = static_cast<int32_t>(row[c]);
                sum_logits += v;
                if (v > best_val) {
                    second_val = best_val;
                    best_val = v;
                    best_idx = static_cast<uint32_t>(c);
                } else if (v > second_val) {
                    second_val = v;
                }
            }
            uint32_t packed = (best_idx << 24)
                ^ (static_cast<uint32_t>(best_val - second_val) << 12)
                ^ static_cast<uint32_t>(sum_logits & 0xFFFu);
            hash = ml::fnv1a_update(hash, packed);
        }
    }

    return hash;
}
