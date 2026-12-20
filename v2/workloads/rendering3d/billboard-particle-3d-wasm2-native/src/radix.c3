module radix;

import sim;

/**
 * 4-pass 8-bit LSD radix sort ordering SortEntry items by ascending `key`.
 * When `key` encodes bitwise-flipped positive view-space depth, ascending key
 * yields strict back-to-front (largest depth first) particle draw order.
 */
fn void sort_back_to_front(SortEntry* a, SortEntry* b, uint count) {
    if (count <= 1) return;

    uint[256] counts;
    SortEntry* src = a;
    SortEntry* dst = b;

    for (uint pass = 0; pass < 4; pass++) {
        uint shift = pass * 8;
        for (uint i = 0; i < 256; i++) counts[i] = 0;

        for (uint i = 0; i < count; i++) {
            uint bucket = (src[i].key >> shift) & 0xFFu;
            counts[bucket]++;
        }

        // Exclusive prefix sum
        uint total = 0;
        for (uint i = 0; i < 256; i++) {
            uint c = counts[i];
            counts[i] = total;
            total += c;
        }

        for (uint i = 0; i < count; i++) {
            uint bucket = (src[i].key >> shift) & 0xFFu;
            uint pos = counts[bucket]++;
            dst[pos] = src[i];
        }

        SortEntry* tmp = src;
        src = dst;
        dst = tmp;
    }
    // After 4 passes (even number), result is back in `a`.
}

fn uint depth_to_desc_key(float view_depth) @inline {
    // Convert positive view_depth to monotonically decreasing uint key (farther -> smaller key)
    float clamped = view_depth < 0.01f ? 0.01f : view_depth;
    uint bits = *(uint*)&clamped;
    return ~bits;
}
