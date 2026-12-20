#include "crdt.hpp"
#include <string.h>
#include <wasm_simd128.h>
#include "xxhash.h"

static bool same_key_dot(const DotEntry &a, const DotEntry &b) {
    return a.kind == b.kind && a.key == b.key && a.elem_id == b.elem_id && a.dot == b.dot;
}

void CausalContext::reset() {
    memset(vv, 0, sizeof(vv));
    cloud_len = 0;
}

bool CausalContext::contains(Dot d) const {
    if (d.replica < MAX_REPLICAS && d.seq <= vv[d.replica]) {
        return true;
    }
    uint32_t lo = 0, hi = cloud_len;
    while (lo < hi) {
        uint32_t mid = lo + ((hi - lo) >> 1);
        if (cloud[mid] == d) return true;
        if (cloud[mid] < d) lo = mid + 1;
        else hi = mid;
    }
    return false;
}

Dot CausalContext::next_dot(uint8_t replica) {
    vv[replica]++;
    return Dot{replica, vv[replica]};
}

void CausalContext::insert_dot(Dot d) {
    if (d.replica < MAX_REPLICAS && d.seq <= vv[d.replica]) {
        return;
    }
    if (d.replica < MAX_REPLICAS && d.seq == vv[d.replica] + 1u) {
        vv[d.replica]++;
        compact();
        return;
    }
    uint32_t pos = 0;
    while (pos < cloud_len && cloud[pos] < d) pos++;
    if (pos < cloud_len && cloud[pos] == d) return;
    if (cloud_len < MAX_CLOUD) {
        if (pos < cloud_len) {
            memmove(&cloud[pos + 1], &cloud[pos], (cloud_len - pos) * sizeof(Dot));
        }
        cloud[pos] = d;
        cloud_len++;
    }
}

void CausalContext::compact() {
    bool changed = true;
    while (changed) {
        changed = false;
        uint32_t write_idx = 0;
        for (uint32_t i = 0; i < cloud_len; i++) {
            Dot d = cloud[i];
            if (d.replica < MAX_REPLICAS && d.seq <= vv[d.replica]) {
                changed = true;
                continue;
            }
            if (d.replica < MAX_REPLICAS && d.seq == vv[d.replica] + 1u) {
                vv[d.replica]++;
                changed = true;
                continue;
            }
            cloud[write_idx++] = d;
        }
        cloud_len = write_idx;
    }
}

void CausalContext::join(const CausalContext &other) {
    /* SIMD128 parallel element-wise max on 8x32-bit version vector */
    v128_t a0 = wasm_v128_load(&vv[0]);
    v128_t b0 = wasm_v128_load(&other.vv[0]);
    wasm_v128_store(&vv[0], wasm_u32x4_max(a0, b0));

    v128_t a1 = wasm_v128_load(&vv[4]);
    v128_t b1 = wasm_v128_load(&other.vv[4]);
    wasm_v128_store(&vv[4], wasm_u32x4_max(a1, b1));

    for (uint32_t i = 0; i < other.cloud_len; i++) {
        insert_dot(other.cloud[i]);
    }
    compact();
}

bool CausalContext::equals(const CausalContext &other) const {
    v128_t a0 = wasm_v128_load(&vv[0]);
    v128_t b0 = wasm_v128_load(&other.vv[0]);
    v128_t a1 = wasm_v128_load(&vv[4]);
    v128_t b1 = wasm_v128_load(&other.vv[4]);
    if (wasm_i32x4_bitmask(wasm_i32x4_eq(a0, b0)) != 0xF) return false;
    if (wasm_i32x4_bitmask(wasm_i32x4_eq(a1, b1)) != 0xF) return false;
    if (cloud_len != other.cloud_len) return false;
    for (uint32_t i = 0; i < cloud_len; i++) {
        if (!(cloud[i] == other.cloud[i])) return false;
    }
    return true;
}

void CRDTMap::init(uint8_t rid) {
    replica_id = rid;
    ctx.reset();
    entry_count = 0;
}

static void init_delta(CRDTMap &delta, uint8_t rid) {
    delta.replica_id = rid;
    delta.ctx.reset();
    delta.entry_count = 0;
}

void CRDTMap::lww_put(uint32_t key, uint64_t value, uint64_t ts, CRDTMap &delta_out) {
    init_delta(delta_out, replica_id);
    /* Remove prior observed LWW dots for `key` and record them in delta's causal context */
    uint32_t w = 0;
    for (uint32_t i = 0; i < entry_count; i++) {
        if (entries[i].kind == KIND_LWW_REG && entries[i].key == key) {
            delta_out.ctx.insert_dot(entries[i].dot);
            continue;
        }
        entries[w++] = entries[i];
    }
    entry_count = w;

    Dot d = ctx.next_dot(replica_id);
    DotEntry ne{key, 0u, d, value, ts, KIND_LWW_REG};
    if (entry_count < MAX_DOT_ENTS) {
        entries[entry_count++] = ne;
    }
    delta_out.ctx.insert_dot(d);
    delta_out.entries[delta_out.entry_count++] = ne;
}

void CRDTMap::lww_remove(uint32_t key, CRDTMap &delta_out) {
    init_delta(delta_out, replica_id);
    uint32_t w = 0;
    for (uint32_t i = 0; i < entry_count; i++) {
        if (entries[i].kind == KIND_LWW_REG && entries[i].key == key) {
            delta_out.ctx.insert_dot(entries[i].dot);
            continue;
        }
        entries[w++] = entries[i];
    }
    entry_count = w;
}

void CRDTMap::orset_add(uint32_t key, uint32_t elem_id, CRDTMap &delta_out) {
    init_delta(delta_out, replica_id);
    uint32_t w = 0;
    for (uint32_t i = 0; i < entry_count; i++) {
        if (entries[i].kind == KIND_OR_SET && entries[i].key == key && entries[i].elem_id == elem_id) {
            delta_out.ctx.insert_dot(entries[i].dot);
            continue;
        }
        entries[w++] = entries[i];
    }
    entry_count = w;

    Dot d = ctx.next_dot(replica_id);
    DotEntry ne{key, elem_id, d, 1ULL, 0ULL, KIND_OR_SET};
    if (entry_count < MAX_DOT_ENTS) {
        entries[entry_count++] = ne;
    }
    delta_out.ctx.insert_dot(d);
    delta_out.entries[delta_out.entry_count++] = ne;
}

void CRDTMap::orset_remove(uint32_t key, uint32_t elem_id, CRDTMap &delta_out) {
    init_delta(delta_out, replica_id);
    uint32_t w = 0;
    for (uint32_t i = 0; i < entry_count; i++) {
        if (entries[i].kind == KIND_OR_SET && entries[i].key == key && entries[i].elem_id == elem_id) {
            delta_out.ctx.insert_dot(entries[i].dot);
            continue;
        }
        entries[w++] = entries[i];
    }
    entry_count = w;
}

void CRDTMap::ew_enable(uint32_t key, CRDTMap &delta_out) {
    init_delta(delta_out, replica_id);
    uint32_t w = 0;
    for (uint32_t i = 0; i < entry_count; i++) {
        if (entries[i].kind == KIND_EW_FLAG && entries[i].key == key) {
            delta_out.ctx.insert_dot(entries[i].dot);
            continue;
        }
        entries[w++] = entries[i];
    }
    entry_count = w;

    Dot d = ctx.next_dot(replica_id);
    DotEntry ne{key, 0u, d, 1ULL, 0ULL, KIND_EW_FLAG};
    if (entry_count < MAX_DOT_ENTS) {
        entries[entry_count++] = ne;
    }
    delta_out.ctx.insert_dot(d);
    delta_out.entries[delta_out.entry_count++] = ne;
}

void CRDTMap::ew_disable(uint32_t key, CRDTMap &delta_out) {
    init_delta(delta_out, replica_id);
    uint32_t w = 0;
    for (uint32_t i = 0; i < entry_count; i++) {
        if (entries[i].kind == KIND_EW_FLAG && entries[i].key == key) {
            delta_out.ctx.insert_dot(entries[i].dot);
            continue;
        }
        entries[w++] = entries[i];
    }
    entry_count = w;
}

static DotEntry g_join_buf[MAX_DOT_ENTS];

void CRDTMap::join(const CRDTMap &other) {
    uint32_t out_n = 0;

    /* Keep entries from `this` that are either in `other` or unseen by `other.ctx` */
    for (uint32_t i = 0; i < entry_count; i++) {
        const DotEntry &e = entries[i];
        bool in_other = false;
        for (uint32_t j = 0; j < other.entry_count; j++) {
            if (same_key_dot(e, other.entries[j])) {
                in_other = true;
                break;
            }
        }
        if (in_other || !other.ctx.contains(e.dot)) {
            if (out_n < MAX_DOT_ENTS) g_join_buf[out_n++] = e;
        }
    }

    /* Add entries from `other` that were NOT in `this` and unseen by `this.ctx` */
    for (uint32_t j = 0; j < other.entry_count; j++) {
        const DotEntry &e = other.entries[j];
        if (!ctx.contains(e.dot)) {
            bool dup = false;
            for (uint32_t i = 0; i < out_n; i++) {
                if (same_key_dot(g_join_buf[i], e)) {
                    dup = true;
                    break;
                }
            }
            if (!dup && out_n < MAX_DOT_ENTS) {
                g_join_buf[out_n++] = e;
            }
        }
    }

    entry_count = out_n;
    if (out_n > 0) {
        memcpy(entries, g_join_buf, out_n * sizeof(DotEntry));
    }
    ctx.join(other.ctx);
}

bool CRDTMap::lww_get(uint32_t key, uint64_t &val_out) const {
    bool found = false;
    uint64_t best_ts = 0;
    uint8_t best_rep = 0;
    uint64_t best_val = 0;

    for (uint32_t i = 0; i < entry_count; i++) {
        const DotEntry &e = entries[i];
        if (e.kind != KIND_LWW_REG || e.key != key) continue;
        if (!found || e.ts > best_ts || (e.ts == best_ts && e.dot.replica > best_rep) ||
            (e.ts == best_ts && e.dot.replica == best_rep && e.dot.seq > best_val)) {
            found = true;
            best_ts = e.ts;
            best_rep = e.dot.replica;
            best_val = e.value;
        }
    }
    if (found) val_out = best_val;
    return found;
}

bool CRDTMap::orset_contains(uint32_t key, uint32_t elem_id) const {
    for (uint32_t i = 0; i < entry_count; i++) {
        if (entries[i].kind == KIND_OR_SET && entries[i].key == key && entries[i].elem_id == elem_id) {
            return true;
        }
    }
    return false;
}

uint32_t CRDTMap::orset_size(uint32_t key) const {
    uint32_t elems[128];
    uint32_t n = 0;
    for (uint32_t i = 0; i < entry_count; i++) {
        if (entries[i].kind != KIND_OR_SET || entries[i].key != key) continue;
        uint32_t eid = entries[i].elem_id;
        bool seen = false;
        for (uint32_t j = 0; j < n; j++) {
            if (elems[j] == eid) {
                seen = true;
                break;
            }
        }
        if (!seen && n < 128u) elems[n++] = eid;
    }
    return n;
}

bool CRDTMap::ew_read(uint32_t key) const {
    for (uint32_t i = 0; i < entry_count; i++) {
        if (entries[i].kind == KIND_EW_FLAG && entries[i].key == key) {
            return true;
        }
    }
    return false;
}

static bool entry_less(const DotEntry &a, const DotEntry &b) {
    if (a.kind != b.kind) return a.kind < b.kind;
    if (a.key != b.key) return a.key < b.key;
    if (a.elem_id != b.elem_id) return a.elem_id < b.elem_id;
    return a.dot < b.dot;
}

uint64_t CRDTMap::canonical_digest() const {
    /* Copy and insertion-sort entries to compute order-independent XXH64 over state + context */
    static DotEntry sorted[MAX_DOT_ENTS];
    for (uint32_t i = 0; i < entry_count; i++) {
        DotEntry cur = entries[i];
        uint32_t j = i;
        while (j > 0 && entry_less(cur, sorted[j - 1])) {
            sorted[j] = sorted[j - 1];
            j--;
        }
        sorted[j] = cur;
    }

    uint64_t h = XXH64(ctx.vv, sizeof(ctx.vv), 0x9e3779b97f4a7c15ULL);
    if (ctx.cloud_len > 0) {
        h ^= XXH64(ctx.cloud, ctx.cloud_len * sizeof(Dot), h);
    }
    if (entry_count > 0) {
        h ^= XXH64(sorted, entry_count * sizeof(DotEntry), h ^ 0xbf58476d1ce4e5b9ULL);
    }
    return h;
}
