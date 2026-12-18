module main;
import simhash;
import pigeonhole;

PigeonholeIndex g_index;
ulong[pigeonhole::MAX_DOCS] g_sigs;
uint[pigeonhole::MAX_DOCS] g_hits;
uint[pigeonhole::MAX_DOCS] g_ref_hits;

fn ulong fnv_mix(ulong h, ulong v) {
    h ^= v;
    return h * 1099511628211UL;
}

fn ulong next_rng(ulong* state) {
    *state += 0x9e3779b97f4a7c15UL;
    ulong z = *state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

fn usz brute_force_hamming(ulong* sigs, usz n, ulong query_sig, uint max_dist, uint* out_ids, usz cap) {
    usz cnt = 0;
    for (usz i = 0; i < n; i++) {
        if (simhash::hamming64(sigs[i], query_sig) <= max_dist) {
            if (cnt < cap) {
                out_ids[cnt] = (uint)i;
                cnt += 1;
            }
        }
    }
    return cnt;
}

fn ulong benchmark() @export("benchmark") {
    ulong h = 14695981039346656037UL;
    ulong rng = 0xCAFE1234DEADBEEFUL;

    uint[48] tokens;
    int[48] weights;

    for (uint pass = 0; pass < 3; pass++) {
        usz n_docs = 512 + (usz)pass * 256;
        pigeonhole::index_init(&g_index);

        // Generate clustered near-duplicate documents via weighted shingle streams + 1..3 bit perturbations
        for (usz d = 0; d < n_docs; d++) {
            if ((d % 4) == 0) {
                for (usz k = 0; k < 48; k++) {
                    ulong r = next_rng(&rng);
                    tokens[k] = (uint)(r & 0xFFFFF);
                    weights[k] = (int)(1 + ((r >> 20) & 7));
                }
                g_sigs[d] = simhash::compute_simhash(&tokens[0], &weights[0], 48);
            } else {
                // Perturb parent prototype by 1..3 bits or 1..2 shingle edits
                ulong base_sig = g_sigs[d - (d % 4)];
                if ((d % 2) == 1) {
                    uint flips = 1 + (uint)(next_rng(&rng) % 3);
                    for (uint f = 0; f < flips; f++) {
                        uint bit = (uint)(next_rng(&rng) & 63);
                        base_sig ^= (1UL << bit);
                    }
                    g_sigs[d] = base_sig;
                } else {
                    // Mutate 2 tokens of the shingle vector and recompute SimHash
                    for (usz k = 0; k < 48; k++) {
                        ulong r = next_rng(&rng);
                        if (k < 2) {
                            tokens[k] = (uint)(r & 0xFFFFF);
                        }
                        weights[k] = (int)(1 + ((r >> 20) & 7));
                    }
                    g_sigs[d] = simhash::compute_simhash(&tokens[0], &weights[0], 48);
                }
            }
        }

        pigeonhole::index_build(&g_index, &g_sigs[0], n_docs);

        // Query 192 probes (mix of exact cluster heads and 1..3-bit perturbed fingerprints)
        for (usz q = 0; q < 192; q++) {
            ulong q_sig = g_sigs[(q * 13) % n_docs];
            uint n_mut = (uint)(q % 4); // 0, 1, 2, 3 bit flips
            for (uint m = 0; m < n_mut; m++) {
                uint bit = (uint)(next_rng(&rng) & 63);
                q_sig ^= (1UL << bit);
            }

            usz got_cnt = pigeonhole::query_within_hamming3(&g_index, q_sig, 3, &g_hits[0], pigeonhole::MAX_DOCS);
            usz ref_cnt = brute_force_hamming(&g_sigs[0], n_docs, q_sig, 3, &g_ref_hits[0], pigeonhole::MAX_DOCS);

            if (got_cnt != ref_cnt) {
                return 0xDEAD0001UL;
            }
            for (usz k = 0; k < got_cnt; k++) {
                if (g_hits[k] != g_ref_hits[k]) {
                    return 0xDEAD0002UL;
                }
                h = fnv_mix(h, (ulong)g_hits[k]);
            }
            h = fnv_mix(h, (ulong)got_cnt);
        }

        h = fnv_mix(h, g_index.candidates_checked);
        h = fnv_mix(h, (ulong)n_docs);
    }

    return h;
}
