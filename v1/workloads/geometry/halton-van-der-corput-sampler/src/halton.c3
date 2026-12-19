module halton;

const uint MAX_DIMS = 16;

const uint[MAX_DIMS] PRIME_BASES = {
    2, 3, 5, 7, 11, 13, 17, 19,
    23, 29, 31, 37, 41, 43, 47, 53
};

struct HaltonSampler {
    uint dims;
    uint[MAX_DIMS] bases;
    double[MAX_DIMS] inv_bases;
    uint[MAX_DIMS] scramble_keys;
}

fn void sampler_init(HaltonSampler* s, uint dims) {
    if (dims > MAX_DIMS) dims = MAX_DIMS;
    s.dims = dims;
    for (uint d = 0; d < dims; d++) {
        uint b = PRIME_BASES[d];
        s.bases[d] = b;
        s.inv_bases[d] = 1.0 / (double)b;
        s.scramble_keys[d] = (b * 2654435761u) ^ (d * 0x9e3779b9u + 0x517cc1b7u);
    }
}

fn double radical_inverse(ulong index, uint base, double inv_base) {
    double f = 1.0;
    double r = 0.0;
    ulong i = index;
    ulong b = (ulong)base;
    while (i > 0) {
        f *= inv_base;
        ulong q = i / b;
        ulong digit = i - q * b;
        r += f * (double)digit;
        i = q;
    }
    return r;
}

fn uint permute_digit(uint digit, uint base, uint key, uint depth) {
    // Deterministic bijective linear-congruential permutation mod prime base
    uint a = (key | 1u) % base;
    if (a == 0) a = 1;
    uint c = ((key >> 8) + depth * 17u + 3u) % base;
    return (a * digit + c) % base;
}

fn double radical_inverse_scrambled(ulong index, uint base, double inv_base, uint key) {
    double f = 1.0;
    double r = 0.0;
    ulong i = index;
    ulong b = (ulong)base;
    uint depth = 0;
    while (i > 0) {
        f *= inv_base;
        ulong q = i / b;
        uint digit = (uint)(i - q * b);
        uint p_digit = permute_digit(digit, base, key, depth);
        r += f * (double)p_digit;
        i = q;
        depth += 1;
    }
    return r;
}

fn void halton_sample(HaltonSampler* s, ulong index, double* out_coords, bool scrambled) {
    for (uint d = 0; d < s.dims; d++) {
        if (scrambled) {
            out_coords[d] = radical_inverse_scrambled(index, s.bases[d], s.inv_bases[d], s.scramble_keys[d]);
        } else {
            out_coords[d] = radical_inverse(index, s.bases[d], s.inv_bases[d]);
        }
    }
}
