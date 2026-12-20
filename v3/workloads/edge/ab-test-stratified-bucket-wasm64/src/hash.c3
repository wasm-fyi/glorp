module hash;

const ulong FNV_OFFSET_64 = 14695981039346656037;
const ulong FNV_PRIME_64  = 1099511628211;

fn ulong fnv1a64_bytes(char* data, uint len, ulong seed) {
    ulong h = seed;
    for (uint i = 0; i < len; i++) {
        h ^= (ulong)data[i];
        h *= FNV_PRIME_64;
    }
    return h;
}

fn ulong fnv1a64_salted_unit(char* layer_salt, uint salt_len, char* unit_id, uint unit_len) {
    ulong h = FNV_OFFSET_64;
    for (uint i = 0; i < salt_len; i++) {
        h ^= (ulong)layer_salt[i];
        h *= FNV_PRIME_64;
    }
    // Domain separator ':' between salt and unit key
    h ^= (ulong)':';
    h *= FNV_PRIME_64;
    for (uint i = 0; i < unit_len; i++) {
        h ^= (ulong)unit_id[i];
        h *= FNV_PRIME_64;
    }
    // Final Murmur-style avalanche so adjacent unit IDs spread uniformly across 1024 slots
    h ^= h >> 33;
    h *= 0xff51afd7ed558ccd;
    h ^= h >> 33;
    return h;
}

fn ulong fnv1a64_u32(ulong h, uint v) {
    for (uint s = 0; s < 32; s += 8) {
        h ^= (ulong)((v >> s) & 0xFF);
        h *= FNV_PRIME_64;
    }
    return h;
}
