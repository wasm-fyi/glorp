module bjorklund;

const usz MAX_STEPS = 64;

struct PatternRing {
    ulong bits;
    uint steps;
    uint pulses;
    uint rotation;
}

// Bjorklund's Euclidean rhythm algorithm distributing k pulses maximally evenly across n steps.
fn PatternRing bjorklund_generate(uint k, uint n, uint rotation) {
    PatternRing r;
    r.bits = 0;
    r.steps = n;
    r.pulses = k;
    r.rotation = (n > 0) ? (rotation % n) : 0;

    if (n == 0 || k == 0) return r;
    if (n > MAX_STEPS) n = (uint)MAX_STEPS;
    if (k >= n) {
        r.bits = (n == 64) ? ~0UL : ((1UL << n) - 1UL);
        return r;
    }

    // Each group i holds an array of bits encoded as length + bitmask (packed sequence)
    // Since n <= 64, we store sequences as flattened byte arrays or bitmasks + lengths!
    ulong[MAX_STEPS] seq_bits;
    uint[MAX_STEPS] seq_len;

    for (uint i = 0; i < n; i++) {
        seq_bits[i] = (i < k) ? 1UL : 0UL;
        seq_len[i] = 1;
    }

    uint num_front = k;
    uint num_back = n - k;

    while (num_back > 1) {
        uint pair_count = (num_front < num_back) ? num_front : num_back;
        for (uint i = 0; i < pair_count; i++) {
            uint back_idx = num_front + i;
            // Append back sequence to front sequence (MSB-first order)
            seq_bits[i] = (seq_bits[i] << seq_len[back_idx]) | seq_bits[back_idx];
            seq_len[i] += seq_len[back_idx];
        }

        if (num_front <= num_back) {
            // Remaining back sequences stay at indices pair_count .. num_front + num_back - 1
            uint rem = num_back - pair_count;
            for (uint i = 0; i < rem; i++) {
                seq_bits[pair_count + i] = seq_bits[num_front + pair_count + i];
                seq_len[pair_count + i] = seq_len[num_front + pair_count + i];
            }
            num_front = pair_count;
            num_back = rem;
        } else {
            // Leftover front sequences move into back region
            uint rem_front = num_front - pair_count;
            for (uint i = 0; i < rem_front; i++) {
                seq_bits[pair_count + i] = seq_bits[pair_count + i];
                seq_len[pair_count + i] = seq_len[pair_count + i];
            }
            num_front = pair_count;
            num_back = rem_front;
        }
    }

    // Concatenate remaining groups into flat bit-packed ring (step 0 at bit 0)
    ulong raw = 0;
    uint pos = 0;
    uint total_groups = num_front + num_back;
    for (uint g = 0; g < total_groups; g++) {
        uint len = seq_len[g];
        ulong bits = seq_bits[g];
        for (uint b = len; b > 0; b--) {
            ulong bit = (bits >> (b - 1)) & 1UL;
            if (bit != 0) {
                raw |= (1UL << pos);
            }
            pos++;
        }
    }

    // Apply rotation
    if (r.rotation != 0) {
        ulong rotated = 0;
        for (uint i = 0; i < n; i++) {
            uint src = (i + n - r.rotation) % n;
            if (((raw >> src) & 1UL) != 0) {
                rotated |= (1UL << i);
            }
        }
        r.bits = rotated;
    } else {
        r.bits = raw;
    }
    return r;
}

fn bool ring_at(PatternRing* r, uint step) {
    if (r.steps == 0) return false;
    uint idx = step % r.steps;
    return ((r.bits >> idx) & 1UL) != 0;
}

fn uint ring_popcount(PatternRing* r) {
    uint c = 0;
    for (uint i = 0; i < r.steps; i++) {
        if (((r.bits >> i) & 1UL) != 0) c++;
    }
    return c;
}

// Verify maximal evenness: all inter-onset intervals are floor(n/k) or ceil(n/k)
fn bool ring_is_maximally_even(PatternRing* r) {
    if (r.pulses == 0) return r.bits == 0;
    if (ring_popcount(r) != r.pulses) return false;
    if (r.pulses == 1) return true;

    uint[MAX_STEPS] onsets;
    uint cnt = 0;
    for (uint i = 0; i < r.steps; i++) {
        if (((r.bits >> i) & 1UL) != 0) {
            onsets[cnt++] = i;
        }
    }
    uint min_ioi = r.steps / r.pulses;
    uint max_ioi = (r.steps + r.pulses - 1) / r.pulses;
    for (uint i = 0; i < cnt; i++) {
        uint next = (i + 1 < cnt) ? onsets[i + 1] : (onsets[0] + r.steps);
        uint ioi = next - onsets[i];
        if (ioi < min_ioi || ioi > max_ioi) return false;
    }
    return true;
}
