module pair_filter;

extern(C) @nogc nothrow:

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

enum uint MAX_BODIES = 512;
enum uint EXCL_CAP = 2048;
enum uint EXCL_MASK = EXCL_CAP - 1;
enum uint MAX_CANDIDATES = 8192;

// Collision layer bit constants
enum uint LAYER_TERRAIN    = 1u << 0;
enum uint LAYER_PROP       = 1u << 1;
enum uint LAYER_RAG_TORSO  = 1u << 2;
enum uint LAYER_RAG_UPPER  = 1u << 3;
enum uint LAYER_RAG_LOWER  = 1u << 4;
enum uint LAYER_PROJECTILE = 1u << 5;
enum uint LAYER_TRIGGER    = 1u << 6;
enum uint LAYER_DEBRIS     = 1u << 7;

enum ubyte FLAG_STATIC   = 1 << 0;
enum ubyte FLAG_SLEEPING = 1 << 1;
enum ubyte FLAG_TRIGGER  = 1 << 2;

struct BodyFilter {
    uint group_bits;
    uint mask_bits;
    short group_index;
    ushort ragdoll_id;
    ubyte flags;
    ubyte pad;
}

enum ubyte VERDICT_REJECT_SLEEP_STATIC = 0;
enum ubyte VERDICT_REJECT_GROUP_INDEX  = 1;
enum ubyte VERDICT_REJECT_BITMASK      = 2;
enum ubyte VERDICT_REJECT_EXCLUSION    = 3;
enum ubyte VERDICT_ACCEPT_NARROWPHASE  = 4;
enum ubyte VERDICT_ACCEPT_TRIGGER      = 5;

struct FilterStats {
    uint total_candidates;
    uint reject_sleep_static;
    uint reject_group_index;
    uint reject_bitmask;
    uint reject_exclusion;
    uint accept_narrowphase;
    uint accept_trigger;
}

struct FilterEngine {
    BodyFilter[MAX_BODIES] bodies;
    ulong[EXCL_CAP] excl_keys;
    ulong[MAX_CANDIDATES] cand_keys;
    ulong[MAX_CANDIDATES] accepted_keys;
    uint body_count;
    uint cand_count;
    uint accepted_count;
    FilterStats stats;
}

pragma(inline, true)
ulong pack_pair_key(uint a, uint b) {
    uint lo = a < b ? a : b;
    uint hi = a < b ? b : a;
    return (cast(ulong)lo << 32) | cast(ulong)hi;
}

pragma(inline, true)
uint hash_u64(ulong k) {
    k ^= k >> 33;
    k *= 0xff51afd7ed558ccdUL;
    k ^= k >> 33;
    k *= 0xc4ceb9fe1a85ec53UL;
    k ^= k >> 33;
    return cast(uint)k & EXCL_MASK;
}

void engine_reset(FilterEngine* e) {
    e.body_count = 0;
    e.cand_count = 0;
    e.accepted_count = 0;
    for (uint i = 0; i < EXCL_CAP; i++) {
        e.excl_keys[i] = 0;
    }
    e.stats = FilterStats(0, 0, 0, 0, 0, 0, 0);
}

void exclusion_insert(FilterEngine* e, uint a, uint b) {
    if (a == b) return;
    ulong key = pack_pair_key(a, b) + 1UL; // +1 so (0,0) sentinel is unused
    uint slot = hash_u64(key);
    for (uint probe = 0; probe < EXCL_CAP; probe++) {
        ulong cur = e.excl_keys[slot];
        if (cur == 0 || cur == key) {
            e.excl_keys[slot] = key;
            return;
        }
        slot = (slot + 1u) & EXCL_MASK;
    }
}

bool exclusion_contains(const(FilterEngine)* e, ulong packed_key) {
    ulong key = packed_key + 1UL;
    uint slot = hash_u64(key);
    for (uint probe = 0; probe < 64; probe++) {
        ulong cur = e.excl_keys[slot];
        if (cur == 0) return false;
        if (cur == key) return true;
        slot = (slot + 1u) & EXCL_MASK;
    }
    return false;
}

ubyte evaluate_pair(const(FilterEngine)* e, uint a, uint b) {
    const(BodyFilter)* fa = &e.bodies[a];
    const(BodyFilter)* fb = &e.bodies[b];

    // 1. Both bodies inactive (static or sleeping) cannot generate active contacts
    bool a_inactive = (fa.flags & (FLAG_STATIC | FLAG_SLEEPING)) != 0;
    bool b_inactive = (fb.flags & (FLAG_STATIC | FLAG_SLEEPING)) != 0;
    if (a_inactive && b_inactive) {
        return VERDICT_REJECT_SLEEP_STATIC;
    }

    // 2. Signed groupIndex override (Box2D/Bullet semantics)
    if (fa.group_index != 0 && fa.group_index == fb.group_index) {
        if (fa.group_index < 0) return VERDICT_REJECT_GROUP_INDEX;
        // Positive groupIndex forces collision unless explicitly excluded by joint
        ulong key_pos = pack_pair_key(a, b);
        if (exclusion_contains(e, key_pos)) return VERDICT_REJECT_EXCLUSION;
        if (((fa.flags | fb.flags) & FLAG_TRIGGER) != 0) return VERDICT_ACCEPT_TRIGGER;
        return VERDICT_ACCEPT_NARROWPHASE;
    }

    // 3. Symmetric 32-bit group/mask broadphase filter
    bool pass_mask = ((fa.group_bits & fb.mask_bits) != 0u) && ((fb.group_bits & fa.mask_bits) != 0u);
    if (!pass_mask) {
        return VERDICT_REJECT_BITMASK;
    }

    // 4. Packed uint64 joint-exclusion lookup
    ulong key = pack_pair_key(a, b);
    if (exclusion_contains(e, key)) {
        return VERDICT_REJECT_EXCLUSION;
    }

    if (((fa.flags | fb.flags) & FLAG_TRIGGER) != 0) {
        return VERDICT_ACCEPT_TRIGGER;
    }
    return VERDICT_ACCEPT_NARROWPHASE;
}

void run_broadphase_filter(FilterEngine* e) {
    e.accepted_count = 0;
    e.stats = FilterStats(e.cand_count, 0, 0, 0, 0, 0, 0);

    for (uint i = 0; i < e.cand_count; i++) {
        ulong key = e.cand_keys[i];
        uint a = cast(uint)(key >> 32);
        uint b = cast(uint)(key & 0xFFFFFFFFUL);
        ubyte v = evaluate_pair(e, a, b);
        switch (v) {
            case VERDICT_REJECT_SLEEP_STATIC:
                e.stats.reject_sleep_static++;
                break;
            case VERDICT_REJECT_GROUP_INDEX:
                e.stats.reject_group_index++;
                break;
            case VERDICT_REJECT_BITMASK:
                e.stats.reject_bitmask++;
                break;
            case VERDICT_REJECT_EXCLUSION:
                e.stats.reject_exclusion++;
                break;
            case VERDICT_ACCEPT_TRIGGER:
                e.stats.accept_trigger++;
                e.accepted_keys[e.accepted_count++] = key | (1UL << 63);
                break;
            case VERDICT_ACCEPT_NARROWPHASE:
                e.stats.accept_narrowphase++;
                e.accepted_keys[e.accepted_count++] = key;
                break;
            default:
                break;
        }
    }
}
