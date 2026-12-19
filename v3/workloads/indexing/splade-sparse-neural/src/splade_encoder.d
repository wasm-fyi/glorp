module splade_encoder;

import types;

extern (C) @nogc nothrow:

// Deterministic SplitMix64 PRNG
ulong splitmix64(ulong* state) {
    *state += 0x9e3779b97f4a7c15UL;
    ulong z = *state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

// Fast integer approximation of log(1 + ReLU(x)) scaled to quantized u8 (0..255).
// Models SPLADE++ saturation: w = round(255 * log2(1 + relu_q) / log2(1 + max_logit)).
private ubyte splade_saturate_u8(int raw_logit) {
    if (raw_logit <= 0) return 0;
    uint x = cast(uint)raw_logit;
    // Piecewise log1p approximation in fixed point (Q8):
    // bit-scan gives floor(log2(1 + x)), linear interpolation within octave.
    uint v = x + 1u;
    uint msb = 0;
    uint tmp = v;
    while (tmp > 1u) {
        tmp >>= 1;
        msb++;
    }
    uint base = 1u << msb;
    uint frac = ((v - base) << 5) >> msb; // 0..31
    uint log_q5 = (msb << 5) + frac;       // up to ~12 * 32 = 384
    uint scaled = (log_q5 * 255u) / 340u;
    if (scaled == 0) scaled = 1;
    if (scaled > 255u) scaled = 255u;
    return cast(ubyte)scaled;
}

// Synthesizes a document's lexical tokens and applies a deterministic neural
// term-expansion projection (MLM head + ReLU + log1p saturation + top-k pruning).
void encode_splade_document(uint doc_id, ulong* rng, SparseDoc* out_doc) {
    out_doc.doc_id = doc_id;

    // 8..16 core lexical tokens clustered across topic centroids
    uint topic = doc_id % 16u;
    uint base_lex = 8u + cast(uint)(splitmix64(rng) % 9u);

    uint[MAX_DOC_TERMS] cand_terms;
    ubyte[MAX_DOC_TERMS] cand_weights;
    uint cand_count = 0;

    // Lexical anchor tokens + learned neural expansion neighbors
    for (uint i = 0; i < base_lex && cand_count < MAX_DOC_TERMS; i++) {
        uint tok;
        if ((i & 3u) == 0) {
            // Topic-concentrated token (higher DF, moderate learned weight)
            tok = (topic * 96u + cast(uint)(splitmix64(rng) % 96u)) % VOCAB_SIZE;
        } else {
            // Zipfian-like selective token across vocabulary
            uint r = cast(uint)(splitmix64(rng) & 0xFFFFu);
            tok = ((r * r) >> 16) % VOCAB_SIZE;
        }

        int logit = 120 + cast(int)(splitmix64(rng) % 1800u);
        ubyte w = splade_saturate_u8(logit);
        cand_terms[cand_count] = tok;
        cand_weights[cand_count] = w;
        cand_count++;

        // Neural MLM expansion: each lexical token activates 2 related semantic tokens
        for (uint e = 0; e < 2 && cand_count < MAX_DOC_TERMS; e++) {
            uint exp_tok = (tok * 37u + 131u * (e + 1u) + topic * 19u) % VOCAB_SIZE;
            int exp_logit = 40 + cast(int)(splitmix64(rng) % 950u) - cast(int)(e * 120u);
            ubyte ew = splade_saturate_u8(exp_logit);
            if (ew >= 8) {
                cand_terms[cand_count] = exp_tok;
                cand_weights[cand_count] = ew;
                cand_count++;
            }
        }
    }

    // Sort by term_id and deduplicate by taking max learned weight
    for (uint i = 1; i < cand_count; i++) {
        uint kt = cand_terms[i];
        ubyte kw = cand_weights[i];
        uint j = i;
        while (j > 0 && cand_terms[j - 1] > kt) {
            cand_terms[j] = cand_terms[j - 1];
            cand_weights[j] = cand_weights[j - 1];
            j--;
        }
        cand_terms[j] = kt;
        cand_weights[j] = kw;
    }

    uint uniq = 0;
    for (uint i = 0; i < cand_count; i++) {
        if (uniq > 0 && out_doc.terms[uniq - 1].term_id == cand_terms[i]) {
            if (cand_weights[i] > out_doc.terms[uniq - 1].weight) {
                out_doc.terms[uniq - 1].weight = cand_weights[i];
            }
        } else {
            out_doc.terms[uniq].term_id = cand_terms[i];
            out_doc.terms[uniq].weight = cand_weights[i];
            uniq++;
        }
    }
    out_doc.len = uniq;
}

// Encodes a sparse neural query with term expansion and top-k pruning
uint encode_splade_query(uint qid, ulong* rng, SparseEntry* out_terms) {
    uint topic = qid % 16u;
    uint n_base = 3u + cast(uint)(splitmix64(rng) % 4u);
    uint[MAX_QUERY_TERMS] qt;
    ubyte[MAX_QUERY_TERMS] qw;
    uint count = 0;

    for (uint i = 0; i < n_base && count < MAX_QUERY_TERMS; i++) {
        uint tok = (topic * 96u + cast(uint)(splitmix64(rng) % 96u)) % VOCAB_SIZE;
        int logit = 300 + cast(int)(splitmix64(rng) % 1600u);
        qt[count] = tok;
        qw[count] = splade_saturate_u8(logit);
        count++;

        // Query-side neural expansion
        for (uint e = 0; e < 2 && count < MAX_QUERY_TERMS; e++) {
            uint exp_tok = (tok * 37u + 131u * (e + 1u) + topic * 19u) % VOCAB_SIZE;
            int exp_logit = 90 + cast(int)(splitmix64(rng) % 850u);
            ubyte ew = splade_saturate_u8(exp_logit);
            if (ew >= 16) {
                qt[count] = exp_tok;
                qw[count] = ew;
                count++;
            }
        }
    }

    // Sort & deduplicate
    for (uint i = 1; i < count; i++) {
        uint kt = qt[i];
        ubyte kw = qw[i];
        uint j = i;
        while (j > 0 && qt[j - 1] > kt) {
            qt[j] = qt[j - 1];
            qw[j] = qw[j - 1];
            j--;
        }
        qt[j] = kt;
        qw[j] = kw;
    }

    uint uniq = 0;
    for (uint i = 0; i < count; i++) {
        if (uniq > 0 && out_terms[uniq - 1].term_id == qt[i]) {
            if (qw[i] > out_terms[uniq - 1].weight) {
                out_terms[uniq - 1].weight = qw[i];
            }
        } else {
            out_terms[uniq].term_id = qt[i];
            out_terms[uniq].weight = qw[i];
            uniq++;
        }
    }
    return uniq;
}
