module hpack_table;

const usz STATIC_COUNT = 61;
const usz DYN_CAP_ENTRIES = 256;
const usz DYN_STR_POOL = 16384;

struct StaticEntry {
    char* name;
    usz name_len;
    char* val;
    usz val_len;
}

const StaticEntry[STATIC_COUNT] STATIC_TABLE = {
    { ":authority", 10, "", 0 },
    { ":method", 7, "GET", 3 },
    { ":method", 7, "POST", 4 },
    { ":path", 5, "/", 1 },
    { ":path", 5, "/index.html", 11 },
    { ":scheme", 7, "http", 4 },
    { ":scheme", 7, "https", 5 },
    { ":status", 7, "200", 3 },
    { ":status", 7, "204", 3 },
    { ":status", 7, "206", 3 },
    { ":status", 7, "304", 3 },
    { ":status", 7, "400", 3 },
    { ":status", 7, "404", 3 },
    { ":status", 7, "500", 3 },
    { "accept-charset", 14, "", 0 },
    { "accept-encoding", 15, "gzip, deflate", 13 },
    { "accept-language", 15, "", 0 },
    { "accept-ranges", 13, "", 0 },
    { "accept", 6, "", 0 },
    { "access-control-allow-origin", 27, "", 0 },
    { "age", 3, "", 0 },
    { "allow", 5, "", 0 },
    { "authorization", 13, "", 0 },
    { "cache-control", 13, "", 0 },
    { "content-disposition", 19, "", 0 },
    { "content-encoding", 16, "", 0 },
    { "content-language", 16, "", 0 },
    { "content-length", 14, "", 0 },
    { "content-location", 16, "", 0 },
    { "content-range", 13, "", 0 },
    { "content-type", 12, "", 0 },
    { "cookie", 6, "", 0 },
    { "date", 4, "", 0 },
    { "etag", 4, "", 0 },
    { "expect", 6, "", 0 },
    { "expires", 7, "", 0 },
    { "from", 4, "", 0 },
    { "host", 4, "", 0 },
    { "if-match", 8, "", 0 },
    { "if-modified-since", 17, "", 0 },
    { "if-none-match", 13, "", 0 },
    { "if-range", 8, "", 0 },
    { "if-unmodified-since", 19, "", 0 },
    { "last-modified", 13, "", 0 },
    { "link", 4, "", 0 },
    { "location", 8, "", 0 },
    { "max-forwards", 12, "", 0 },
    { "proxy-authenticate", 18, "", 0 },
    { "proxy-authorization", 19, "", 0 },
    { "range", 5, "", 0 },
    { "referer", 7, "", 0 },
    { "refresh", 7, "", 0 },
    { "retry-after", 11, "", 0 },
    { "server", 6, "", 0 },
    { "set-cookie", 10, "", 0 },
    { "strict-transport-security", 25, "", 0 },
    { "transfer-encoding", 17, "", 0 },
    { "user-agent", 10, "", 0 },
    { "vary", 4, "", 0 },
    { "via", 3, "", 0 },
    { "www-authenticate", 16, "", 0 },
};

struct DynSlot {
    ushort name_off;
    ushort name_len;
    ushort val_off;
    ushort val_len;
    usz entry_size;
}

struct DynamicTable {
    DynSlot[DYN_CAP_ENTRIES] slots;
    char[DYN_STR_POOL] pool;
    usz pool_pos;
    usz head; // newest entry index in ring
    usz count;
    usz cur_size;
    usz max_size;
    usz evictions;
}

fn void dyn_init(DynamicTable* dt, usz max_sz) {
    dt.pool_pos = 0;
    dt.head = 0;
    dt.count = 0;
    dt.cur_size = 0;
    dt.max_size = max_sz;
    dt.evictions = 0;
}

fn bool str_eq(char* a, usz alen, char* b, usz blen) @inline {
    if (alen != blen) return false;
    for (usz i = 0; i < alen; i++) {
        if (a[i] != b[i]) return false;
    }
    return true;
}

fn void dyn_evict_oldest(DynamicTable* dt) {
    if (dt.count == 0) return;
    usz tail = (dt.head + DYN_CAP_ENTRIES - (dt.count - 1)) % DYN_CAP_ENTRIES;
    dt.cur_size -= dt.slots[tail].entry_size;
    dt.count--;
    dt.evictions++;
}

fn void dyn_compact_pool(DynamicTable* dt) {
    char[DYN_STR_POOL] tmp;
    usz new_pos = 0;
    // Copy active entries in FIFO order from oldest to newest
    for (usz age = dt.count; age > 0; age--) {
        usz idx = (dt.head + DYN_CAP_ENTRIES - (age - 1)) % DYN_CAP_ENTRIES;
        DynSlot* s = &dt.slots[idx];
        for (usz i = 0; i < (usz)s.name_len; i++) tmp[new_pos + i] = dt.pool[(usz)s.name_off + i];
        s.name_off = (ushort)new_pos;
        new_pos += (usz)s.name_len;
        for (usz i = 0; i < (usz)s.val_len; i++) tmp[new_pos + i] = dt.pool[(usz)s.val_off + i];
        s.val_off = (ushort)new_pos;
        new_pos += (usz)s.val_len;
    }
    for (usz i = 0; i < new_pos; i++) dt.pool[i] = tmp[i];
    dt.pool_pos = new_pos;
}

fn void dyn_set_max_size(DynamicTable* dt, usz new_max) {
    dt.max_size = new_max;
    while (dt.cur_size > dt.max_size && dt.count > 0) {
        dyn_evict_oldest(dt);
    }
}

fn void dyn_insert(DynamicTable* dt, char* name, usz nlen, char* val, usz vlen) {
    usz esize = nlen + vlen + 32;
    if (esize > dt.max_size) {
        while (dt.count > 0) dyn_evict_oldest(dt);
        return;
    }
    while (dt.count > 0 && (dt.cur_size + esize > dt.max_size || dt.count >= DYN_CAP_ENTRIES)) {
        dyn_evict_oldest(dt);
    }
    if (dt.pool_pos + nlen + vlen > DYN_STR_POOL) {
        dyn_compact_pool(dt);
        if (dt.pool_pos + nlen + vlen > DYN_STR_POOL) return;
    }
    // Copy name & val BEFORE moving if they point inside pool (not expected, but safe).
    ushort noff = (ushort)dt.pool_pos;
    for (usz i = 0; i < nlen; i++) dt.pool[dt.pool_pos++] = name[i];
    ushort voff = (ushort)dt.pool_pos;
    for (usz i = 0; i < vlen; i++) dt.pool[dt.pool_pos++] = val[i];

    if (dt.count > 0) {
        dt.head = (dt.head + 1) % DYN_CAP_ENTRIES;
    } else {
        dt.head = 0;
    }
    dt.slots[dt.head] = {
        noff,
        (ushort)nlen,
        voff,
        (ushort)vlen,
        esize,
    };
    dt.count++;
    dt.cur_size += esize;
}

// Lookup 1-based HPACK index (1..61 static, 62..61+count dynamic).
fn bool get_entry(
    DynamicTable* dt,
    usz index,
    char** out_name,
    usz* out_nlen,
    char** out_val,
    usz* out_vlen
) {
    if (index == 0) return false;
    if (index <= STATIC_COUNT) {
        StaticEntry* e = &STATIC_TABLE[index - 1];
        *out_name = e.name;
        *out_nlen = e.name_len;
        *out_val = e.val;
        *out_vlen = e.val_len;
        return true;
    }
    usz d_idx = index - STATIC_COUNT - 1;
    if (d_idx >= dt.count) return false;
    usz slot_idx = (dt.head + DYN_CAP_ENTRIES - d_idx) % DYN_CAP_ENTRIES;
    DynSlot* s = &dt.slots[slot_idx];
    *out_name = &dt.pool[s.name_off];
    *out_nlen = (usz)s.name_len;
    *out_val = &dt.pool[s.val_off];
    *out_vlen = (usz)s.val_len;
    return true;
}

// Searches static + dynamic tables; sets exact_idx (0 if none) and name_idx (0 if none).
fn void find_match(
    DynamicTable* dt,
    char* name,
    usz nlen,
    char* val,
    usz vlen,
    usz* exact_idx,
    usz* name_idx
) {
    *exact_idx = 0;
    *name_idx = 0;
    for (usz i = 0; i < STATIC_COUNT; i++) {
        if (str_eq(STATIC_TABLE[i].name, STATIC_TABLE[i].name_len, name, nlen)) {
            if (*name_idx == 0) *name_idx = i + 1;
            if (str_eq(STATIC_TABLE[i].val, STATIC_TABLE[i].val_len, val, vlen)) {
                *exact_idx = i + 1;
                return;
            }
        }
    }
    for (usz d = 0; d < dt.count; d++) {
        usz slot_idx = (dt.head + DYN_CAP_ENTRIES - d) % DYN_CAP_ENTRIES;
        DynSlot* s = &dt.slots[slot_idx];
        if (str_eq(&dt.pool[s.name_off], (usz)s.name_len, name, nlen)) {
            if (*name_idx == 0) *name_idx = STATIC_COUNT + 1 + d;
            if (str_eq(&dt.pool[s.val_off], (usz)s.val_len, val, vlen)) {
                *exact_idx = STATIC_COUNT + 1 + d;
                return;
            }
        }
    }
}
