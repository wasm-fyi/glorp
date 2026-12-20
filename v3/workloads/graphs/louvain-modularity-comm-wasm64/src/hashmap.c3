module hashmap;

import types;

fn void nb_map_hard_reset(types::NeighborCommMap* m) {
    m.cur_stamp = 1;
    m.touched_count = 0;
    for (int i = 0; i < types::COMM_HASH_CAP; i++) {
        m.stamps[i] = 0;
    }
}

fn void nb_map_clear(types::NeighborCommMap* m) @inline {
    m.cur_stamp++;
    m.touched_count = 0;
    if (m.cur_stamp == 0) {
        nb_map_hard_reset(m);
    }
}

fn uint hash_comm(int key) @inline {
    uint x = (uint)key;
    x ^= x >> 16;
    x *= 0x7feb352d;
    x ^= x >> 15;
    x *= 0x846ca68b;
    x ^= x >> 16;
    return x & (uint)types::COMM_HASH_MASK;
}

fn void nb_map_add(types::NeighborCommMap* m, int comm_id, double w) @inline {
    uint idx = hash_comm(comm_id);
    uint st = m.cur_stamp;
    while (true) {
        if (m.stamps[idx] != st) {
            m.stamps[idx] = st;
            m.keys[idx] = comm_id;
            m.vals[idx] = w;
            m.touched[m.touched_count++] = comm_id;
            return;
        }
        if (m.keys[idx] == comm_id) {
            m.vals[idx] += w;
            return;
        }
        idx = (idx + 1) & (uint)types::COMM_HASH_MASK;
    }
}

fn double nb_map_get(types::NeighborCommMap* m, int comm_id) @inline {
    uint idx = hash_comm(comm_id);
    uint st = m.cur_stamp;
    while (m.stamps[idx] == st) {
        if (m.keys[idx] == comm_id) {
            return m.vals[idx];
        }
        idx = (idx + 1) & (uint)types::COMM_HASH_MASK;
    }
    return 0.0;
}

// ---------------------------------------------------------------------------
// Supergraph Inter-Community Edge Aggregator Hash Map
// ---------------------------------------------------------------------------
fn void edge_map_hard_reset(types::EdgeAggMap* m) {
    m.cur_stamp = 1;
    m.used_count = 0;
    for (int i = 0; i < types::EDGE_HASH_CAP; i++) {
        m.stamps[i] = 0;
    }
}

fn void edge_map_clear(types::EdgeAggMap* m) @inline {
    m.cur_stamp++;
    m.used_count = 0;
    if (m.cur_stamp == 0) {
        edge_map_hard_reset(m);
    }
}

fn uint hash_edge_key(ulong key) @inline {
    ulong x = key;
    x ^= x >> 33;
    x *= 0xff51afd7ed558ccd;
    x ^= x >> 33;
    return (uint)(x & (ulong)types::EDGE_HASH_MASK);
}

fn void edge_map_add(types::EdgeAggMap* m, int u, int v, double w) @inline {
    if (u > v) {
        int tmp = u;
        u = v;
        v = tmp;
    }
    ulong key = ((ulong)(uint)u << 32) | (ulong)(uint)v;
    uint idx = hash_edge_key(key);
    uint st = m.cur_stamp;
    while (true) {
        if (m.stamps[idx] != st) {
            m.stamps[idx] = st;
            m.keys[idx] = key;
            m.vals[idx] = w;
            if (m.used_count < types::MAX_RAW_EDGES) {
                m.used_slots[m.used_count++] = (int)idx;
            }
            return;
        }
        if (m.keys[idx] == key) {
            m.vals[idx] += w;
            return;
        }
        idx = (idx + 1) & (uint)types::EDGE_HASH_MASK;
    }
}
