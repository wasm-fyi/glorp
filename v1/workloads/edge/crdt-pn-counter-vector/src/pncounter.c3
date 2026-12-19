module pncounter;

import vclock;

struct PnCounter {
    ulong[vclock::MAX_REPLICAS] p;
    ulong[vclock::MAX_REPLICAS] n;
    VersionVector vv;
}

fn void pn_init(PnCounter* c) {
    for (uint i = 0; i < vclock::MAX_REPLICAS; i++) {
        c.p[i] = 0;
        c.n[i] = 0;
    }
    vclock::vv_init(&c.vv);
}

fn void pn_increment(PnCounter* c, uint replica, ulong delta) {
    if (replica < vclock::MAX_REPLICAS) {
        c.p[replica] += delta;
        vclock::vv_tick(&c.vv, replica);
    }
}

fn void pn_decrement(PnCounter* c, uint replica, ulong delta) {
    if (replica < vclock::MAX_REPLICAS) {
        c.n[replica] += delta;
        vclock::vv_tick(&c.vv, replica);
    }
}

fn long pn_value(PnCounter* c) {
    ulong sum_p = 0;
    ulong sum_n = 0;
    for (uint i = 0; i < vclock::MAX_REPLICAS; i++) {
        sum_p += c.p[i];
        sum_n += c.n[i];
    }
    return (long)sum_p - (long)sum_n;
}

fn void pn_join(PnCounter* dst, PnCounter* src) {
    for (uint i = 0; i < vclock::MAX_REPLICAS; i++) {
        if (src.p[i] > dst.p[i]) dst.p[i] = src.p[i];
        if (src.n[i] > dst.n[i]) dst.n[i] = src.n[i];
    }
    vclock::vv_join(&dst.vv, &src.vv);
}

fn CausalOrder pn_lattice_compare(PnCounter* a, PnCounter* b) {
    bool a_lt = false;
    bool a_gt = false;
    for (uint i = 0; i < vclock::MAX_REPLICAS; i++) {
        if (a.p[i] < b.p[i]) {
            a_lt = true;
        } else if (a.p[i] > b.p[i]) {
            a_gt = true;
        }
        if (a.n[i] < b.n[i]) {
            a_lt = true;
        } else if (a.n[i] > b.n[i]) {
            a_gt = true;
        }
    }
    CausalOrder vv_ord = vclock::vv_compare(&a.vv, &b.vv);
    if (vv_ord == CausalOrder.BEFORE) {
        a_lt = true;
    } else if (vv_ord == CausalOrder.AFTER) {
        a_gt = true;
    } else if (vv_ord == CausalOrder.CONCURRENT) {
        a_lt = true;
        a_gt = true;
    }
    if (!a_lt && !a_gt) return CausalOrder.EQUAL;
    if (a_lt && !a_gt) return CausalOrder.BEFORE;
    if (!a_lt && a_gt) return CausalOrder.AFTER;
    return CausalOrder.CONCURRENT;
}

fn bool pn_dominates(PnCounter* a, PnCounter* b) {
    CausalOrder ord = pn_lattice_compare(a, b);
    return ord == CausalOrder.EQUAL || ord == CausalOrder.AFTER;
}

fn bool pn_equal(PnCounter* a, PnCounter* b) {
    return pn_lattice_compare(a, b) == CausalOrder.EQUAL;
}
