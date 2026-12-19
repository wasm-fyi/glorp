module sketch;

alias Vec4u32 = uint[<4>];

const uint ROWS = 4;
const uint COLS = 1024;
const uint COL_MASK = COLS - 1;
const uint TOP_K = 32;
const uint HT_CAP = 128;
const uint HT_MASK = HT_CAP - 1;

const int HT_EMPTY = -1;
const int HT_TOMB  = -2;

const Vec4u32 HASH_MUL_A = { 0x9E3779B1u, 0x85EBCA77u, 0xC2B2AE3Du, 0x27D4EB2Fu };
const Vec4u32 HASH_MUL_B = { 0x165667B1u, 0x94D049BBu, 0x7FEB352Du, 0x846CA68Bu };
const Vec4u32 HASH_SEED  = { 0x13579BDFu, 0x2468ACE0u, 0xDEADBEEFu, 0xCAFEBABEu };

struct HeapEntry
{
    uint prefix;
    uint count;
}

struct HeavyHitterMonitor
{
    uint[COLS * ROWS] counters;
    HeapEntry[TOP_K] heap;
    uint[HT_CAP] ht_keys;
    int[HT_CAP] ht_pos;
    uint heap_len;
    ulong total_packets;
    ulong total_bytes;
    ulong heap_evictions;
}

fn void monitor_init(HeavyHitterMonitor* m)
{
    for (uint i = 0; i < COLS * ROWS; i++)
    {
        m.counters[i] = 0;
    }
    for (uint i = 0; i < HT_CAP; i++)
    {
        m.ht_keys[i] = 0;
        m.ht_pos[i] = HT_EMPTY;
    }
    for (uint i = 0; i < TOP_K; i++)
    {
        m.heap[i].prefix = 0;
        m.heap[i].count = 0;
    }
    m.heap_len = 0;
    m.total_packets = 0;
    m.total_bytes = 0;
    m.heap_evictions = 0;
}

fn uint hash_u32(uint x) @inline
{
    x ^= x >> 16;
    x *= 0x7FEB352Du;
    x ^= x >> 15;
    x *= 0x846CA68Bu;
    x ^= x >> 16;
    return x;
}

fn Vec4u32 sketch_cols_simd(uint key) @inline
{
    Vec4u32 v = { key, key, key, key };
    v = (v ^ HASH_SEED) * HASH_MUL_A;
    v = (v ^ (v >> 15)) * HASH_MUL_B;
    v = v ^ (v >> 16);
    Vec4u32 mask = { COL_MASK, COL_MASK, COL_MASK, COL_MASK };
    return v & mask;
}

fn int ht_find(HeavyHitterMonitor* m, uint prefix)
{
    uint idx = hash_u32(prefix) & HT_MASK;
    for (uint s = 0; s < HT_CAP; s++)
    {
        int pos = m.ht_pos[idx];
        if (pos == HT_EMPTY) return -1;
        if (pos >= 0 && m.ht_keys[idx] == prefix) return pos;
        idx = (idx + 1u) & HT_MASK;
    }
    return -1;
}

fn void ht_set(HeavyHitterMonitor* m, uint prefix, int heap_idx)
{
    uint idx = hash_u32(prefix) & HT_MASK;
    int first_tomb = -1;
    for (uint s = 0; s < HT_CAP; s++)
    {
        int pos = m.ht_pos[idx];
        if (pos == HT_EMPTY)
        {
            uint dst = (first_tomb >= 0) ? (uint)first_tomb : idx;
            m.ht_keys[dst] = prefix;
            m.ht_pos[dst] = heap_idx;
            return;
        }
        if (pos == HT_TOMB && first_tomb < 0)
        {
            first_tomb = (int)idx;
        }
        else if (pos >= 0 && m.ht_keys[idx] == prefix)
        {
            m.ht_pos[idx] = heap_idx;
            return;
        }
        idx = (idx + 1u) & HT_MASK;
    }
    if (first_tomb >= 0)
    {
        m.ht_keys[first_tomb] = prefix;
        m.ht_pos[first_tomb] = heap_idx;
    }
}

fn void ht_remove(HeavyHitterMonitor* m, uint prefix)
{
    uint idx = hash_u32(prefix) & HT_MASK;
    for (uint s = 0; s < HT_CAP; s++)
    {
        int pos = m.ht_pos[idx];
        if (pos == HT_EMPTY) return;
        if (pos >= 0 && m.ht_keys[idx] == prefix)
        {
            m.ht_pos[idx] = HT_TOMB;
            return;
        }
        idx = (idx + 1u) & HT_MASK;
    }
}

fn void heap_swap(HeavyHitterMonitor* m, uint a, uint b) @inline
{
    HeapEntry tmp = m.heap[a];
    m.heap[a] = m.heap[b];
    m.heap[b] = tmp;
    ht_set(m, m.heap[a].prefix, (int)a);
    ht_set(m, m.heap[b].prefix, (int)b);
}

fn void heap_sift_up(HeavyHitterMonitor* m, uint idx)
{
    while (idx > 0u)
    {
        uint parent = (idx - 1u) >> 1;
        if (m.heap[idx].count >= m.heap[parent].count) break;
        heap_swap(m, idx, parent);
        idx = parent;
    }
}

fn void heap_sift_down(HeavyHitterMonitor* m, uint idx)
{
    while (true)
    {
        uint left = (idx << 1) + 1u;
        if (left >= m.heap_len) break;
        uint right = left + 1u;
        uint smallest = left;
        if (right < m.heap_len && m.heap[right].count < m.heap[left].count)
        {
            smallest = right;
        }
        if (m.heap[idx].count <= m.heap[smallest].count) break;
        heap_swap(m, idx, smallest);
        idx = smallest;
    }
}

fn uint observe_prefix(HeavyHitterMonitor* m, uint prefix, uint weight)
{
    m.total_packets++;
    m.total_bytes += (ulong)weight;

    Vec4u32 cols = sketch_cols_simd(prefix);
    uint i0 = cols[0];
    uint i1 = COLS + cols[1];
    uint i2 = (COLS * 2u) + cols[2];
    uint i3 = (COLS * 3u) + cols[3];

    uint c0 = m.counters[i0];
    uint c1 = m.counters[i1];
    uint c2 = m.counters[i2];
    uint c3 = m.counters[i3];

    uint min_c = c0;
    if (c1 < min_c) min_c = c1;
    if (c2 < min_c) min_c = c2;
    if (c3 < min_c) min_c = c3;

    // Conservative update: only raise counters that are below (min_c + weight)
    uint est = min_c + weight;
    if (c0 < est) m.counters[i0] = est;
    if (c1 < est) m.counters[i1] = est;
    if (c2 < est) m.counters[i2] = est;
    if (c3 < est) m.counters[i3] = est;

    int pos = ht_find(m, prefix);
    if (pos >= 0)
    {
        if (est > m.heap[pos].count)
        {
            m.heap[pos].count = est;
            heap_sift_down(m, (uint)pos);
        }
    }
    else if (m.heap_len < TOP_K)
    {
        uint idx = m.heap_len++;
        m.heap[idx].prefix = prefix;
        m.heap[idx].count = est;
        ht_set(m, prefix, (int)idx);
        heap_sift_up(m, idx);
    }
    else if (est > m.heap[0].count)
    {
        ht_remove(m, m.heap[0].prefix);
        m.heap[0].prefix = prefix;
        m.heap[0].count = est;
        ht_set(m, prefix, 0);
        heap_sift_down(m, 0u);
        m.heap_evictions++;
    }

    return est;
}

fn void decay_epoch_simd(HeavyHitterMonitor* m)
{
    for (uint i = 0; i < COLS * ROWS; i += 4u)
    {
        Vec4u32 v = *(Vec4u32*)&m.counters[i];
        v = v >> 1;
        *(Vec4u32*)&m.counters[i] = v;
    }
    for (uint k = 0; k < m.heap_len; k++)
    {
        m.heap[k].count = m.heap[k].count >> 1;
    }
}
