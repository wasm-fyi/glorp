module main;

import vclock;
import pncounter;

const uint NUM_POPS = 12;
const uint NUM_COUNTERS = 48;

PnCounter[NUM_COUNTERS][NUM_POPS] g_cluster;

fn ulong fnv1a64_u32(ulong h, uint v) {
    for (uint s = 0; s < 32; s += 8) {
        h ^= (ulong)((v >> s) & 0xFF);
        h *= 1099511628211;
    }
    return h;
}

fn ulong fnv1a64_u64(ulong h, ulong v) {
    h = fnv1a64_u32(h, (uint)(v & 0xFFFFFFFF));
    return fnv1a64_u32(h, (uint)(v >> 32));
}

fn ulong splitmix64(ulong* state) {
    ulong z = (*state += 0x9e3779b97f4a7c15);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn bool verify_lattice_laws() {
    PnCounter a;
    PnCounter b;
    PnCounter c;
    pncounter::pn_init(&a);
    pncounter::pn_init(&b);
    pncounter::pn_init(&c);

    pncounter::pn_increment(&a, 0, 15);
    pncounter::pn_decrement(&a, 0, 4);
    pncounter::pn_increment(&b, 1, 9);
    pncounter::pn_decrement(&b, 1, 12);
    pncounter::pn_increment(&c, 2, 7);

    // Concurrent check before join
    if (pncounter::pn_lattice_compare(&a, &b) != CausalOrder.CONCURRENT) return false;
    if (pncounter::pn_dominates(&a, &b) || pncounter::pn_dominates(&b, &a)) return false;

    // Commutativity: join(a, b) == join(b, a)
    PnCounter ab = a;
    pncounter::pn_join(&ab, &b);
    PnCounter ba = b;
    pncounter::pn_join(&ba, &a);
    if (!pncounter::pn_equal(&ab, &ba)) return false;
    if (!pncounter::pn_dominates(&ab, &a) || !pncounter::pn_dominates(&ab, &b)) return false;
    if (pncounter::pn_lattice_compare(&a, &ab) != CausalOrder.BEFORE) return false;
    if (pncounter::pn_lattice_compare(&ab, &a) != CausalOrder.AFTER) return false;

    // Associativity: join(join(a, b), c) == join(a, join(b, c))
    PnCounter abc1 = ab;
    pncounter::pn_join(&abc1, &c);
    PnCounter bc = b;
    pncounter::pn_join(&bc, &c);
    PnCounter abc2 = a;
    pncounter::pn_join(&abc2, &bc);
    if (!pncounter::pn_equal(&abc1, &abc2)) return false;
    if (pncounter::pn_value(&abc1) != 15) return false; // (15-4) + (9-12) + 7 = 15

    // Idempotence: join(abc1, abc1) == abc1
    PnCounter idem = abc1;
    pncounter::pn_join(&idem, &abc1);
    if (!pncounter::pn_equal(&idem, &abc1)) return false;

    return true;
}

fn ulong benchmark() @export("benchmark") {
    if (!verify_lattice_laws()) {
        return 0xDEAD0001;
    }

    for (uint p = 0; p < NUM_POPS; p++) {
        for (uint k = 0; k < NUM_COUNTERS; k++) {
            pncounter::pn_init(&g_cluster[p][k]);
        }
    }

    ulong h = 14695981039346656037;
    ulong rng = 0x504E435244545F31;

    for (uint round = 0; round < 240; round++) {
        // Local increments and decrements across all PoPs
        for (uint p = 0; p < NUM_POPS; p++) {
            for (uint op = 0; op < 4; op++) {
                ulong r = splitmix64(&rng);
                uint k = (uint)(r % NUM_COUNTERS);
                ulong delta = ((r >> 12) & 0x1F) + 1;
                if (((r >> 20) & 3) == 0) {
                    pncounter::pn_decrement(&g_cluster[p][k], p, delta);
                } else {
                    pncounter::pn_increment(&g_cluster[p][k], p, delta);
                }
            }
        }

        // Gossip rounds (simulate partition between PoP groups 0..5 and 6..11 during rounds 60..110)
        bool partitioned = (round >= 60 && round < 110);
        if ((round & 3) == 0) {
            for (uint p = 0; p < NUM_POPS; p++) {
                uint partner = (p + 1 + (round % 5)) % NUM_POPS;
                if (partitioned && ((p < 6) != (partner < 6))) {
                    continue;
                }
                for (uint k = 0; k < NUM_COUNTERS; k++) {
                    CausalOrder ord = pncounter::pn_lattice_compare(&g_cluster[p][k], &g_cluster[partner][k]);
                    h = fnv1a64_u32(h, (uint)ord);
                    pncounter::pn_join(&g_cluster[partner][k], &g_cluster[p][k]);
                    pncounter::pn_join(&g_cluster[p][k], &g_cluster[partner][k]);
                    if (!pncounter::pn_dominates(&g_cluster[p][k], &g_cluster[partner][k])) {
                        return 0xDEAD0002;
                    }
                }
            }
        }

        if ((round % 40) == 39) {
            for (uint k = 0; k < NUM_COUNTERS; k += 6) {
                long v = pncounter::pn_value(&g_cluster[round % NUM_POPS][k]);
                h = fnv1a64_u64(h, (ulong)v);
            }
        }
    }

    // Final ring convergence across all 12 PoPs
    for (uint pass = 0; pass < 2; pass++) {
        for (uint p = 0; p < NUM_POPS; p++) {
            uint next = (p + 1) % NUM_POPS;
            for (uint k = 0; k < NUM_COUNTERS; k++) {
                pncounter::pn_join(&g_cluster[next][k], &g_cluster[p][k]);
            }
        }
    }

    // Verify all PoPs converged identically
    for (uint k = 0; k < NUM_COUNTERS; k++) {
        long val0 = pncounter::pn_value(&g_cluster[0][k]);
        h = fnv1a64_u64(h, (ulong)val0);
        for (uint p = 1; p < NUM_POPS; p++) {
            if (!pncounter::pn_equal(&g_cluster[0][k], &g_cluster[p][k])) {
                return 0xDEAD0003;
            }
        }
        for (uint r = 0; r < NUM_POPS; r++) {
            h = fnv1a64_u64(h, g_cluster[0][k].p[r]);
            h = fnv1a64_u64(h, g_cluster[0][k].n[r]);
            h = fnv1a64_u64(h, g_cluster[0][k].vv.slots[r]);
        }
    }

    return h;
}
