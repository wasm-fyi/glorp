module corpus;

import math_util;
import profile_hmm;

@nogc nothrow:

enum uint NUM_SEQS = 20;

struct SeqBatch {
    ubyte[NUM_SEQS * MAX_SEQ_LEN] data;
    uint[NUM_SEQS] lens;
    uint[NUM_SEQS] true_start;
}

private ubyte sample_cdf(ref ulong rng, const(double)* probs) {
    ulong r = splitmix64(rng) & 0xFFFFFFFFUL;
    double u = cast(double)r / 4294967296.0;
    double acc = 0.0;
    for (uint a = 0; a < ALPHABET - 1; a++) {
        acc += probs[a];
        if (u < acc) return cast(ubyte)a;
    }
    return cast(ubyte)(ALPHABET - 1);
}

void synth_motif_batch(
    ref SeqBatch batch,
    ulong seed,
    uint motif_len,
    const(double)* true_pwm
) {
    ulong rng = seed;
    double[ALPHABET] bg_probs = [0.28, 0.22, 0.22, 0.28];
    double[ALPHABET] ins_probs = [0.25, 0.25, 0.25, 0.25];

    for (uint s = 0; s < NUM_SEQS; s++) {
        uint pos = 0;
        uint fl_left = 14 + cast(uint)(splitmix64(rng) % 18);
        uint fl_right = 14 + cast(uint)(splitmix64(rng) % 18);

        for (uint i = 0; i < fl_left && pos < MAX_SEQ_LEN; i++) {
            batch.data[s * MAX_SEQ_LEN + pos++] = sample_cdf(rng, &bg_probs[0]);
        }
        batch.true_start[s] = pos;

        for (uint k = 0; k < motif_len && pos + 2 < MAX_SEQ_LEN; k++) {
            ulong roll = splitmix64(rng) % 100;
            if (roll < 6) {
                // Deletion at motif position k
                continue;
            }
            batch.data[s * MAX_SEQ_LEN + pos++] = sample_cdf(rng, &true_pwm[k * ALPHABET]);
            if (roll >= 93 && k + 1 < motif_len && pos + 2 < MAX_SEQ_LEN) {
                // Insertion after position k
                batch.data[s * MAX_SEQ_LEN + pos++] = sample_cdf(rng, &ins_probs[0]);
            }
        }

        for (uint i = 0; i < fl_right && pos < MAX_SEQ_LEN; i++) {
            batch.data[s * MAX_SEQ_LEN + pos++] = sample_cdf(rng, &bg_probs[0]);
        }
        batch.lens[s] = pos;
    }
}
