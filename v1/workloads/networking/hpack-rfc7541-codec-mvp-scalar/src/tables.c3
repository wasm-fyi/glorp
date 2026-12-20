module tables;

// RFC 7541 Appendix A Static Table (61 entries) and Circular Dynamic Ring Table

const int STATIC_COUNT = 61;
const int MAX_DYN_ENTRIES = 128;
const int DYN_ARENA_SIZE = 4096;
const int ENTRY_OVERHEAD = 32; // RFC 7541 Section 4.1

struct StaticHeader
{
    char* name;
    ushort name_len;
    char* val;
    ushort val_len;
}

const StaticHeader[STATIC_COUNT] STATIC_TABLE = {
    { ":authority", 10, "", 0 },                          // 1
    { ":method", 7, "GET", 3 },                           // 2
    { ":method", 7, "POST", 4 },                          // 3
    { ":path", 5, "/", 1 },                               // 4
    { ":path", 5, "/index.html", 11 },                    // 5
    { ":scheme", 7, "http", 4 },                          // 6
    { ":scheme", 7, "https", 5 },                         // 7
    { ":status", 7, "200", 3 },                           // 8
    { ":status", 7, "204", 3 },                           // 9
    { ":status", 7, "206", 3 },                           // 10
    { ":status", 7, "304", 3 },                           // 11
    { ":status", 7, "400", 3 },                           // 12
    { ":status", 7, "404", 3 },                           // 13
    { ":status", 7, "500", 3 },                           // 14
    { "accept-charset", 14, "", 0 },                      // 15
    { "accept-encoding", 15, "gzip, deflate", 13 },       // 16
    { "accept-language", 15, "", 0 },                     // 17
    { "accept-ranges", 13, "", 0 },                       // 18
    { "accept", 6, "", 0 },                               // 19
    { "access-control-allow-origin", 27, "", 0 },         // 20
    { "age", 3, "", 0 },                                  // 21
    { "allow", 5, "", 0 },                                // 22
    { "authorization", 13, "", 0 },                       // 23
    { "cache-control", 13, "", 0 },                       // 24
    { "content-disposition", 19, "", 0 },                 // 25
    { "content-encoding", 16, "", 0 },                    // 26
    { "content-language", 16, "", 0 },                    // 27
    { "content-length", 14, "", 0 },                      // 28
    { "content-location", 16, "", 0 },                    // 29
    { "content-range", 13, "", 0 },                       // 30
    { "content-type", 12, "", 0 },                        // 31
    { "cookie", 6, "", 0 },                               // 32
    { "date", 4, "", 0 },                                 // 33
    { "etag", 4, "", 0 },                                 // 34
    { "expect", 6, "", 0 },                               // 35
    { "expires", 7, "", 0 },                              // 36
    { "from", 4, "", 0 },                                 // 37
    { "host", 4, "", 0 },                                 // 38
    { "if-match", 8, "", 0 },                             // 39
    { "if-modified-since", 17, "", 0 },                   // 40
    { "if-none-match", 13, "", 0 },                       // 41
    { "if-range", 8, "", 0 },                             // 42
    { "if-unmodified-since", 19, "", 0 },                 // 43
    { "last-modified", 13, "", 0 },                       // 44
    { "link", 4, "", 0 },                                 // 45
    { "location", 8, "", 0 },                             // 46
    { "max-forwards", 12, "", 0 },                        // 47
    { "proxy-authenticate", 18, "", 0 },                  // 48
    { "proxy-authorization", 19, "", 0 },                 // 49
    { "range", 5, "", 0 },                                // 50
    { "referer", 7, "", 0 },                              // 51
    { "refresh", 7, "", 0 },                              // 52
    { "retry-after", 11, "", 0 },                         // 53
    { "server", 6, "", 0 },                               // 54
    { "set-cookie", 10, "", 0 },                          // 55
    { "strict-transport-security", 25, "", 0 },           // 56
    { "transfer-encoding", 17, "", 0 },                   // 57
    { "user-agent", 10, "", 0 },                          // 58
    { "vary", 4, "", 0 },                                 // 59
    { "via", 3, "", 0 },                                  // 60
    { "www-authenticate", 16, "", 0 }                     // 61
};

struct DynSlot
{
    ushort name_off;
    ushort name_len;
    ushort val_off;
    ushort val_len;
    uint   entry_size;
}

struct DynamicTable
{
    DynSlot[MAX_DYN_ENTRIES] slots;
    char[DYN_ARENA_SIZE] arena;
    int head;        // index of newest entry
    int count;       // number of active entries
    uint size_bytes; // current RFC 7541 dynamic table size
    uint max_bytes;  // configured max dynamic table size
    uint arena_head; // circular write cursor in arena
    uint evictions;  // total evicted entries counter
}

struct HeaderView
{
    char* name;
    ushort name_len;
    char* val;
    ushort val_len;
    bool valid;
}

fn bool bytes_eq(char* a, ushort alen, char* b, ushort blen)
{
    if (alen != blen) return false;
    for (int i = 0; i < (int)alen; i++)
    {
        if (a[i] != b[i]) return false;
    }
    return true;
}

fn void dyn_init(DynamicTable* dt, uint max_size)
{
    dt.head = 0;
    dt.count = 0;
    dt.size_bytes = 0;
    dt.max_bytes = (max_size <= DYN_ARENA_SIZE) ? max_size : DYN_ARENA_SIZE;
    dt.arena_head = 0;
    dt.evictions = 0;
}

fn void dyn_evict_oldest(DynamicTable* dt)
{
    if (dt.count <= 0) return;
    int tail = (dt.head - dt.count + 1 + MAX_DYN_ENTRIES) % MAX_DYN_ENTRIES;
    dt.size_bytes -= dt.slots[tail].entry_size;
    dt.count -= 1;
    dt.evictions += 1;
}

fn void dyn_set_max_size(DynamicTable* dt, uint new_max)
{
    dt.max_bytes = (new_max <= DYN_ARENA_SIZE) ? new_max : DYN_ARENA_SIZE;
    while (dt.size_bytes > dt.max_bytes && dt.count > 0)
    {
        dyn_evict_oldest(dt);
    }
}

fn uint dyn_arena_write(DynamicTable* dt, char* src, ushort len)
{
    uint start = dt.arena_head;
    if (start + (uint)len > DYN_ARENA_SIZE)
    {
        // Wrap cleanly to 0 for contiguous slice access; ensure oldest entries still fit
        start = 0;
    }
    for (ushort i = 0; i < len; i++)
    {
        dt.arena[start + (uint)i] = src[i];
    }
    dt.arena_head = (start + (uint)len) % DYN_ARENA_SIZE;
    return start;
}

fn void dyn_insert(DynamicTable* dt, char* name, ushort name_len, char* val, ushort val_len)
{
    uint esize = (uint)name_len + (uint)val_len + ENTRY_OVERHEAD;
    if (esize > dt.max_bytes)
    {
        // RFC 7541 Section 4.4: inserting entry larger than max empties table
        while (dt.count > 0)
        {
            dyn_evict_oldest(dt);
        }
        return;
    }

    while ((dt.size_bytes + esize > dt.max_bytes || dt.count >= MAX_DYN_ENTRIES) && dt.count > 0)
    {
        dyn_evict_oldest(dt);
    }

    // Copy name/val into temporary local staging in case caller points into evicted slot
    char[256] tmp_n;
    char[512] tmp_v;
    ushort nl = (name_len <= 256) ? name_len : 256;
    ushort vl = (val_len <= 512) ? val_len : 512;
    for (ushort i = 0; i < nl; i++) tmp_n[i] = name[i];
    for (ushort i = 0; i < vl; i++) tmp_v[i] = val[i];

    uint noff = dyn_arena_write(dt, &tmp_n[0], nl);
    uint voff = dyn_arena_write(dt, &tmp_v[0], vl);

    dt.head = (dt.head + 1) % MAX_DYN_ENTRIES;
    dt.slots[dt.head] = {
        (ushort)noff,
        nl,
        (ushort)voff,
        vl,
        esize,
    };
    dt.count += 1;
    dt.size_bytes += esize;
}

fn HeaderView table_get(DynamicTable* dt, uint index)
{
    if (index == 0)
    {
        return { null, 0, null, 0, false };
    }
    if (index <= STATIC_COUNT)
    {
        StaticHeader s = STATIC_TABLE[index - 1];
        return {
            s.name,
            s.name_len,
            s.val,
            s.val_len,
            true,
        };
    }
    uint dyn_idx = index - (uint)STATIC_COUNT - 1;
    if ((int)dyn_idx >= dt.count)
    {
        return { null, 0, null, 0, false };
    }
    int slot_idx = (dt.head - (int)dyn_idx + MAX_DYN_ENTRIES) % MAX_DYN_ENTRIES;
    DynSlot ds = dt.slots[slot_idx];
    return {
        &dt.arena[ds.name_off],
        ds.name_len,
        &dt.arena[ds.val_off],
        ds.val_len,
        true,
    };
}

// Search static + dynamic tables for exact (name, value) match or name-only match.
// Returns (exact_index, name_index).
struct TableMatch
{
    uint exact_idx;
    uint name_idx;
}

fn TableMatch table_find(DynamicTable* dt, char* name, ushort name_len, char* val, ushort val_len)
{
    TableMatch m = { 0, 0 };

    // 1. Check static table
    for (int i = 0; i < STATIC_COUNT; i++)
    {
        StaticHeader s = STATIC_TABLE[i];
        if (bytes_eq(s.name, s.name_len, name, name_len))
        {
            if (m.name_idx == 0) m.name_idx = (uint)(i + 1);
            if (bytes_eq(s.val, s.val_len, val, val_len))
            {
                m.exact_idx = (uint)(i + 1);
                return m;
            }
        }
    }

    // 2. Check dynamic table newest-to-oldest
    for (int d = 0; d < dt.count; d++)
    {
        int slot_idx = (dt.head - d + MAX_DYN_ENTRIES) % MAX_DYN_ENTRIES;
        DynSlot ds = dt.slots[slot_idx];
        char* dn = &dt.arena[ds.name_off];
        if (bytes_eq(dn, ds.name_len, name, name_len))
        {
            uint hp_idx = (uint)(STATIC_COUNT + 1 + d);
            if (m.name_idx == 0) m.name_idx = hp_idx;
            char* dv = &dt.arena[ds.val_off];
            if (bytes_eq(dv, ds.val_len, val, val_len))
            {
                m.exact_idx = hp_idx;
                return m;
            }
        }
    }

    return m;
}
