module tangential_map;

import core.simd;

@nogc nothrow:

enum size_t TMAP_CAP = 16384;
enum size_t TMAP_MASK = TMAP_CAP - 1;
enum ulong EMPTY_KEY = 0xFFFFFFFFFFFFFFFFUL;

// Open-addressed tangential contact history map storing accumulated Mindlin shear displacement.
struct TangentialMap {
    ulong[TMAP_CAP] keys;
    float4[TMAP_CAP] disp;   // (tx, ty, tz, unused)
    uint[TMAP_CAP] lastStep;
    uint activeCount;
    uint collisionProbes;
}

void clearMap(TangentialMap* m) {
    for (size_t i = 0; i < TMAP_CAP; ++i) {
        m.keys[i] = EMPTY_KEY;
        m.disp[i] = [0.0f, 0.0f, 0.0f, 0.0f];
        m.lastStep[i] = 0;
    }
    m.activeCount = 0;
    m.collisionProbes = 0;
}

pragma(inline, true)
ulong makePairKey(uint a, uint b) {
    uint lo = a < b ? a : b;
    uint hi = a < b ? b : a;
    return (cast(ulong) lo << 32) | cast(ulong) hi;
}

pragma(inline, true)
size_t hashKey64(ulong k) {
    k ^= k >> 33;
    k *= 0xff51afd7ed558ccdUL;
    k ^= k >> 33;
    k *= 0xc4ceb9fe1a85ec53UL;
    k ^= k >> 33;
    return cast(size_t)(k & TMAP_MASK);
}

// Lookup or insert tangential spring history slot; lazily recycles stale broken contacts.
size_t acquireContactSlot(TangentialMap* m, ulong key, uint step) {
    size_t idx = hashKey64(key);
    size_t firstAvail = TMAP_CAP;

    for (size_t probe = 0; probe < 48; ++probe) {
        ulong k = m.keys[idx];
        if (k == key) {
            if (m.lastStep[idx] + 1u < step) {
                // Contact was broken earlier and re-formed: reset shear spring history
                m.disp[idx] = [0.0f, 0.0f, 0.0f, 0.0f];
            }
            m.lastStep[idx] = step;
            return idx;
        }
        if (k == EMPTY_KEY) {
            size_t target = (firstAvail < TMAP_CAP) ? firstAvail : idx;
            m.keys[target] = key;
            m.disp[target] = [0.0f, 0.0f, 0.0f, 0.0f];
            m.lastStep[target] = step;
            m.activeCount++;
            return target;
        }
        if (firstAvail == TMAP_CAP && m.lastStep[idx] + 1u < step) {
            firstAvail = idx;
        }
        idx = (idx + 1) & TMAP_MASK;
        m.collisionProbes++;
    }

    if (firstAvail < TMAP_CAP) {
        m.keys[firstAvail] = key;
        m.disp[firstAvail] = [0.0f, 0.0f, 0.0f, 0.0f];
        m.lastStep[firstAvail] = step;
        return firstAvail;
    }
    return TMAP_CAP;
}
