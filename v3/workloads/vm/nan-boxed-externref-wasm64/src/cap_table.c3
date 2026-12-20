module cap_table;

import nanbox;

extern fn int extern_table_init(int capacity);
extern fn void extern_table_set_null(int idx);
extern fn int extern_table_is_null(int idx);
extern fn void extern_table_copy(int dst, int src, int len);
extern fn int extern_table_size();

const uint MAX_CAP_SLOTS = 128;

const uint PERM_READ   = 1 << 0;
const uint PERM_WRITE  = 1 << 1;
const uint PERM_DERIVE = 1 << 2;
const uint PERM_ATTEST = 1 << 3;
const uint PERM_ALL    = PERM_READ | PERM_WRITE | PERM_DERIVE | PERM_ATTEST;

enum CapKind : char {
    CAP_NONE,
    CAP_KEY_HMAC,
    CAP_STREAM_BUF,
    CAP_POLICY_AUDIT,
    CAP_CLOCK,
}

enum CapStatus : char {
    CAP_OK,
    CAP_ERR_BAD_HANDLE,
    CAP_ERR_REVOKED,
    CAP_ERR_DENIED,
    CAP_ERR_FULL,
}

struct CapDescriptor {
    CapKind kind;
    bool active;
    ushort gen;
    uint perms;
    ulong secret_seed;
    ulong accum_state;
    uint calls;
}

struct CapTable {
    CapDescriptor[MAX_CAP_SLOTS] slots;
    uint next_hint;
    ulong audit_log_hash;
    uint revocations;
    uint denials;
}

fn void init(CapTable* ct) {
    *ct = {};
    ct.audit_log_hash = 14695981039346656037;
    extern_table_init((int)MAX_CAP_SLOTS);
    for (uint i = 0; i < MAX_CAP_SLOTS; i++) {
        ct.slots[i].gen = 1;
    }
}

fn nanbox::Value alloc_cap(CapTable* ct, CapKind kind, uint perms, ulong seed) {
    for (uint k = 0; k < MAX_CAP_SLOTS; k++) {
        uint idx = (ct.next_hint + k) % MAX_CAP_SLOTS;
        if (!ct.slots[idx].active) {
            ct.slots[idx].kind = kind;
            ct.slots[idx].active = true;
            ct.slots[idx].perms = perms;
            ct.slots[idx].secret_seed = seed;
            ct.slots[idx].accum_state = seed ^ 0x9e3779b97f4a7c15;
            ct.slots[idx].calls = 0;
            ct.next_hint = (idx + 1) % MAX_CAP_SLOTS;
            extern_table_set_null((int)idx);
            return nanbox::box_extern((ushort)idx, ct.slots[idx].gen);
        }
    }
    return nanbox::box_nil();
}

fn bool resolve(CapTable* ct, nanbox::Value handle, CapDescriptor** out_desc, uint* out_slot, CapStatus* err) {
    if (!nanbox::is_extern(handle)) {
        *err = CAP_ERR_BAD_HANDLE;
        ct.denials++;
        return false;
    }
    uint slot = (uint)nanbox::extern_slot(handle);
    ushort gen = nanbox::extern_gen(handle);
    if (slot >= MAX_CAP_SLOTS) {
        *err = CAP_ERR_BAD_HANDLE;
        ct.denials++;
        return false;
    }
    // Check live Wasm externref table slot integrity
    int tbl_sz = extern_table_size();
    if ((int)slot >= tbl_sz || extern_table_is_null((int)slot) == 0) {
        *err = CAP_ERR_BAD_HANDLE;
        ct.denials++;
        return false;
    }
    CapDescriptor* d = &ct.slots[slot];
    if (!d.active || d.gen != gen) {
        *err = CAP_ERR_REVOKED;
        ct.denials++;
        return false;
    }
    *out_desc = d;
    *out_slot = slot;
    *err = CAP_OK;
    return true;
}

fn nanbox::Value attenuate(CapTable* ct, nanbox::Value handle, uint perm_mask, CapStatus* err) {
    CapDescriptor* src = null;
    uint src_slot = 0;
    if (!resolve(ct, handle, &src, &src_slot, err)) {
        return nanbox::box_nil();
    }
    if ((src.perms & PERM_DERIVE) == 0) {
        *err = CAP_ERR_DENIED;
        ct.denials++;
        return nanbox::box_nil();
    }
    nanbox::Value derived = alloc_cap(ct, src.kind, src.perms & perm_mask, src.secret_seed ^ 0x517cc1b727220a95);
    if (!nanbox::is_extern(derived)) {
        *err = CAP_ERR_FULL;
        return nanbox::box_nil();
    }
    uint dst_slot = (uint)nanbox::extern_slot(derived);
    // Copy externref table entry from source slot to derived slot
    extern_table_copy((int)dst_slot, (int)src_slot, 1);
    ct.slots[dst_slot].accum_state = src.accum_state;
    *err = CAP_OK;
    return derived;
}

fn bool revoke(CapTable* ct, nanbox::Value handle) {
    CapDescriptor* d = null;
    uint slot = 0;
    CapStatus err = CAP_OK;
    if (!resolve(ct, handle, &d, &slot, &err)) {
        return false;
    }
    d.active = false;
    d.gen++;
    d.perms = 0;
    extern_table_set_null((int)slot);
    ct.revocations++;
    return true;
}

fn nanbox::Value host_invoke(CapTable* ct, nanbox::Value handle, uint req_perm, int arg, CapStatus* err) {
    CapDescriptor* d = null;
    uint slot = 0;
    if (!resolve(ct, handle, &d, &slot, err)) {
        return nanbox::box_nil();
    }
    if ((d.perms & req_perm) != req_perm) {
        *err = CAP_ERR_DENIED;
        ct.denials++;
        return nanbox::box_nil();
    }
    d.calls++;
    ulong x = d.accum_state ^ ((ulong)(uint)arg * 0xbf58476d1ce4e5b9);
    x = (x ^ (x >> 30)) * 0x94d049bb133111eb;
    d.accum_state = x;
    ct.audit_log_hash ^= x + (ulong)slot;
    ct.audit_log_hash *= 1099511628211;
    *err = CAP_OK;

    if (d.kind == CAP_CLOCK) {
        return nanbox::box_f64((double)(d.calls * 125) * 0.25 + (double)(x & 0xFF));
    }
    return nanbox::box_i32((int)(uint)(x ^ (x >> 32)));
}
