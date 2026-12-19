module vclock;

const uint MAX_REPLICAS = 16;

enum CausalOrder : int {
    EQUAL,
    BEFORE,
    AFTER,
    CONCURRENT,
}

struct VersionVector {
    ulong[MAX_REPLICAS] slots;
}

fn void vv_init(VersionVector* vv) {
    for (uint i = 0; i < MAX_REPLICAS; i++) {
        vv.slots[i] = 0;
    }
}

fn void vv_tick(VersionVector* vv, uint replica) {
    if (replica < MAX_REPLICAS) {
        vv.slots[replica] += 1;
    }
}

fn void vv_join(VersionVector* dst, VersionVector* src) {
    for (uint i = 0; i < MAX_REPLICAS; i++) {
        if (src.slots[i] > dst.slots[i]) {
            dst.slots[i] = src.slots[i];
        }
    }
}

fn CausalOrder vv_compare(VersionVector* a, VersionVector* b) {
    bool a_lt_b = false;
    bool a_gt_b = false;
    for (uint i = 0; i < MAX_REPLICAS; i++) {
        if (a.slots[i] < b.slots[i]) {
            a_lt_b = true;
        } else if (a.slots[i] > b.slots[i]) {
            a_gt_b = true;
        }
    }
    if (!a_lt_b && !a_gt_b) return CausalOrder.EQUAL;
    if (a_lt_b && !a_gt_b) return CausalOrder.BEFORE;
    if (!a_lt_b && a_gt_b) return CausalOrder.AFTER;
    return CausalOrder.CONCURRENT;
}

fn bool vv_dominates(VersionVector* a, VersionVector* b) {
    CausalOrder ord = vv_compare(a, b);
    return ord == CausalOrder.EQUAL || ord == CausalOrder.AFTER;
}
