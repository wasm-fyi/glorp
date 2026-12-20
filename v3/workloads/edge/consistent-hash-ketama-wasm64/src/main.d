module main;

import md5;
import ketama;

nothrow @nogc extern(C):

void* memcpy(void* dst, const(void)* src, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    const(ubyte)* s = cast(const(ubyte)*)src;
    for (size_t i = 0; i < n; i++) d[i] = s[i];
    return dst;
}

void* memset(void* dst, int c, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    ubyte v = cast(ubyte)c;
    for (size_t i = 0; i < n; i++) d[i] = v;
    return dst;
}

enum uint NUM_KEYS = 8192;

private __gshared KetamaRing g_ring;
private __gshared ushort[NUM_KEYS] g_prevAssign;

private ulong fnv1a64_u32(ulong h, uint v) {
    for (uint s = 0; s < 32; s += 8) {
        h ^= (v >> s) & 0xFFu;
        h *= 1099511628211UL;
    }
    return h;
}

private ulong splitmix64(ulong* state) {
    ulong z = (*state += 0x9e3779b97f4a7c15UL);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

private size_t formatObjectKey(ubyte* dst, uint idx, ulong salt) {
    static immutable char[12] prefix = "/cdn/v2/obj/";
    for (size_t i = 0; i < 12; i++) {
        dst[i] = cast(ubyte)prefix[i];
    }
    size_t pos = 12;
    uint v = idx;
    for (uint d = 0; d < 5; d++) {
        dst[pos + 4 - d] = cast(ubyte)('0' + (v % 10u));
        v /= 10u;
    }
    pos += 5;
    dst[pos++] = '-';
    static immutable char[16] hex = "0123456789abcdef";
    for (uint n = 0; n < 16; n++) {
        dst[pos++] = cast(ubyte)hex[(salt >> ((15u - n) * 4u)) & 0xFu];
    }
    return pos;
}

private bool verifyRingSorted(const KetamaRing* ring) {
    for (uint i = 1; i < ring.pointCount; i++) {
        if (ring.points[i - 1].hash >= ring.points[i].hash) return false;
    }
    return ring.pointCount > 0;
}

private void addInitialPops(KetamaRing* ring) {
    static immutable char[11][24] popNames = [
        "iad-pop-001", "ewr-pop-002", "ord-pop-003", "dfw-pop-004",
        "sjc-pop-005", "lax-pop-006", "sea-pop-007", "mia-pop-008",
        "lhr-pop-009", "ams-pop-010", "fra-pop-011", "cdg-pop-012",
        "mad-pop-013", "waw-pop-014", "sin-pop-015", "nrt-pop-016",
        "hkg-pop-017", "icn-pop-018", "syd-pop-019", "gru-pop-020",
        "yyz-pop-021", "bom-pop-022", "jnb-pop-023", "dxb-pop-024",
    ];
    static immutable uint[24] weights = [
        400, 320, 280, 240, 360, 340, 200, 180,
        420, 350, 380, 300, 160, 140, 310, 390,
        260, 220, 190, 210, 230, 250, 120, 170,
    ];
    for (uint i = 0; i < 24; i++) {
        ringAddNode(ring, popNames[i].ptr, 11, weights[i]);
    }
}

export ulong benchmark() {
    if (!verifyRfc1321Vectors()) {
        return 0xDEAD_0001UL;
    }

    KetamaRing* ring = &g_ring;
    ringInit(ring);
    addInitialPops(ring);

    uint pts0 = ringRebuild(ring);
    if (!verifyRingSorted(ring)) {
        return 0xDEAD_0002UL;
    }

    ulong h = 14695981039346656037UL;
    h = fnv1a64_u32(h, pts0);
    for (uint i = 0; i < pts0; i += 64) {
        h = fnv1a64_u32(h, ring.points[i].hash);
        h = fnv1a64_u32(h, ring.points[i].nodeId);
    }

    // Epoch 0: route 8192 deterministic keys across initial 24-PoP ring.
    ubyte[48] keyBuf;
    ulong rng = 0x4B4554414D413031UL;
    ringResetHits(ring);
    for (uint k = 0; k < NUM_KEYS; k++) {
        ulong salt = splitmix64(&rng);
        size_t len = formatObjectKey(keyBuf.ptr, k, salt);
        uint ptIdx = 0;
        ushort node = ringLookupKey(ring, keyBuf.ptr, len, &ptIdx);
        g_prevAssign[k] = node;
        h = fnv1a64_u32(h, node);
        h = fnv1a64_u32(h, ptIdx);
    }
    for (uint i = 0; i < ring.nodeCount; i++) {
        if (ring.nodes[i].hits == 0) return 0xDEAD_0003UL;
        h = fnv1a64_u32(h, ring.nodes[i].hits);
    }

    // Epoch 1: Remove 3 PoPs (indices 3, 10, 17) and verify consistent-hash stability.
    ring.nodes[3].active = false;
    ring.nodes[10].active = false;
    ring.nodes[17].active = false;
    uint pts1 = ringRebuild(ring);
    if (!verifyRingSorted(ring)) return 0xDEAD_0004UL;
    h = fnv1a64_u32(h, pts1);

    ringResetHits(ring);
    rng = 0x4B4554414D413031UL;
    uint movedFromActive = 0;
    uint movedFromRemoved = 0;
    for (uint k = 0; k < NUM_KEYS; k++) {
        ulong salt = splitmix64(&rng);
        size_t len = formatObjectKey(keyBuf.ptr, k, salt);
        uint ptIdx = 0;
        ushort node = ringLookupKey(ring, keyBuf.ptr, len, &ptIdx);
        ushort prev = g_prevAssign[k];
        if (node != prev) {
            if (prev == 3 || prev == 10 || prev == 17) {
                movedFromRemoved++;
            } else {
                movedFromActive++;
            }
        }
        g_prevAssign[k] = node;
        h = fnv1a64_u32(h, node);
    }
    // In a consistent hash ring, only keys from removed nodes (plus minor weight-rounding boundary shifts) move.
    if (movedFromRemoved == 0 || movedFromActive > NUM_KEYS / 8) {
        return 0xDEAD_0005UL;
    }
    h = fnv1a64_u32(h, movedFromRemoved);
    h = fnv1a64_u32(h, movedFromActive);

    // Epoch 2: Add 2 new PoPs and adjust weights on 2 existing PoPs.
    static immutable char[11] newPopA = "mel-pop-025";
    static immutable char[11] newPopB = "zrh-pop-026";
    ringAddNode(ring, newPopA.ptr, 11, 280);
    ringAddNode(ring, newPopB.ptr, 11, 330);
    ring.nodes[0].weight = 600;
    ring.nodes[14].weight = 480;
    uint pts2 = ringRebuild(ring);
    if (!verifyRingSorted(ring)) return 0xDEAD_0006UL;
    h = fnv1a64_u32(h, pts2);

    ringResetHits(ring);
    rng = 0x4B4554414D413031UL;
    uint movedEpoch2 = 0;
    for (uint k = 0; k < NUM_KEYS; k++) {
        ulong salt = splitmix64(&rng);
        size_t len = formatObjectKey(keyBuf.ptr, k, salt);
        uint ptIdx = 0;
        ushort node = ringLookupKey(ring, keyBuf.ptr, len, &ptIdx);
        if (node != g_prevAssign[k]) movedEpoch2++;
        h = fnv1a64_u32(h, node);
        h = fnv1a64_u32(h, ptIdx);
    }
    h = fnv1a64_u32(h, movedEpoch2);

    for (uint i = 0; i < ring.nodeCount; i++) {
        h = fnv1a64_u32(h, ring.nodes[i].hits);
    }

    return h;
}
