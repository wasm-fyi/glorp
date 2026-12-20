module clock_pro;

const int CAP_M = 512;
const int MAX_TEST = 512;
const int MAX_NODES = 1024;
const int HASH_CAP = 2048;
const int HASH_MASK = HASH_CAP - 1;

const char STATE_FREE = 0;
const char STATE_HOT  = 1;
const char STATE_COLD = 2;
const char STATE_TEST = 3;

const int HT_EMPTY = -1;
const int HT_TOMB  = -2;

struct ClockNode
{
    uint key;
    int prev;
    int next;
    int free_next;
    char state;
    char ref_bit;
    ushort pad;
}

struct ClockProCache
{
    ClockNode[MAX_NODES] nodes;
    int[HASH_CAP] table;
    int free_head;
    int ring_len;
    int hand_hot;
    int hand_cold;
    int hand_test;
    int count_hot;
    int count_cold;
    int count_test;
    int m_cold;
    ulong total_accesses;
    ulong total_hits;
    ulong test_hits;
    ulong promotions;
    ulong demotions;
    ulong evictions;
    double ewma_hit_rate;
}

fn uint hash_u32(uint k) @inline
{
    uint x = k;
    x ^= x >> 16;
    x *= 0x7FEB352Du;
    x ^= x >> 15;
    x *= 0x846CA68Bu;
    x ^= x >> 16;
    return x;
}

fn void cache_init(ClockProCache* c)
{
    for (int i = 0; i < HASH_CAP; i++)
    {
        c.table[i] = HT_EMPTY;
    }
    for (int i = 0; i < MAX_NODES; i++)
    {
        c.nodes[i].key = 0;
        c.nodes[i].prev = -1;
        c.nodes[i].next = -1;
        c.nodes[i].free_next = (i + 1 < MAX_NODES) ? (i + 1) : -1;
        c.nodes[i].state = STATE_FREE;
        c.nodes[i].ref_bit = 0;
        c.nodes[i].pad = 0;
    }
    c.free_head = 0;
    c.ring_len = 0;
    c.hand_hot = -1;
    c.hand_cold = -1;
    c.hand_test = -1;
    c.count_hot = 0;
    c.count_cold = 0;
    c.count_test = 0;
    c.m_cold = CAP_M / 4;
    c.total_accesses = 0;
    c.total_hits = 0;
    c.test_hits = 0;
    c.promotions = 0;
    c.demotions = 0;
    c.evictions = 0;
    c.ewma_hit_rate = 0.0;
}

fn int ht_find(ClockProCache* c, uint key)
{
    uint idx = hash_u32(key) & (uint)HASH_MASK;
    for (int step = 0; step < HASH_CAP; step++)
    {
        int v = c.table[idx];
        if (v == HT_EMPTY) return -1;
        if (v >= 0 && c.nodes[v].key == key) return v;
        idx = (idx + 1u) & (uint)HASH_MASK;
    }
    return -1;
}

fn void ht_insert(ClockProCache* c, uint key, int node_idx)
{
    uint idx = hash_u32(key) & (uint)HASH_MASK;
    int first_tomb = -1;
    for (int step = 0; step < HASH_CAP; step++)
    {
        int v = c.table[idx];
        if (v == HT_EMPTY)
        {
            uint dst = (first_tomb >= 0) ? (uint)first_tomb : idx;
            c.table[dst] = node_idx;
            return;
        }
        if (v == HT_TOMB && first_tomb < 0)
        {
            first_tomb = (int)idx;
        }
        else if (v >= 0 && c.nodes[v].key == key)
        {
            c.table[idx] = node_idx;
            return;
        }
        idx = (idx + 1u) & (uint)HASH_MASK;
    }
    if (first_tomb >= 0)
    {
        c.table[first_tomb] = node_idx;
    }
}

fn void ht_remove(ClockProCache* c, uint key)
{
    uint idx = hash_u32(key) & (uint)HASH_MASK;
    for (int step = 0; step < HASH_CAP; step++)
    {
        int v = c.table[idx];
        if (v == HT_EMPTY) return;
        if (v >= 0 && c.nodes[v].key == key)
        {
            c.table[idx] = HT_TOMB;
            return;
        }
        idx = (idx + 1u) & (uint)HASH_MASK;
    }
}

fn int alloc_node(ClockProCache* c)
{
    int idx = c.free_head;
    if (idx < 0) return -1;
    c.free_head = c.nodes[idx].free_next;
    c.nodes[idx].free_next = -1;
    return idx;
}

fn void free_node(ClockProCache* c, int idx)
{
    c.nodes[idx].state = STATE_FREE;
    c.nodes[idx].ref_bit = 0;
    c.nodes[idx].prev = -1;
    c.nodes[idx].next = -1;
    c.nodes[idx].free_next = c.free_head;
    c.free_head = idx;
}

fn void ring_insert_before_hot(ClockProCache* c, int idx)
{
    if (c.ring_len == 0)
    {
        c.nodes[idx].prev = idx;
        c.nodes[idx].next = idx;
        c.hand_hot = idx;
        c.hand_cold = idx;
        c.hand_test = idx;
        c.ring_len = 1;
        return;
    }
    int anchor = (c.hand_hot >= 0) ? c.hand_hot : c.hand_cold;
    int p = c.nodes[anchor].prev;
    c.nodes[idx].prev = p;
    c.nodes[idx].next = anchor;
    c.nodes[p].next = idx;
    c.nodes[anchor].prev = idx;
    c.ring_len++;
    if (c.hand_hot < 0) c.hand_hot = idx;
    if (c.hand_cold < 0) c.hand_cold = idx;
    if (c.hand_test < 0) c.hand_test = idx;
}

fn void ring_unlink(ClockProCache* c, int idx)
{
    if (c.ring_len <= 0) return;
    if (c.ring_len == 1)
    {
        c.hand_hot = -1;
        c.hand_cold = -1;
        c.hand_test = -1;
        c.ring_len = 0;
        return;
    }
    int p = c.nodes[idx].prev;
    int n = c.nodes[idx].next;
    c.nodes[p].next = n;
    c.nodes[n].prev = p;
    if (c.hand_hot == idx) c.hand_hot = n;
    if (c.hand_cold == idx) c.hand_cold = n;
    if (c.hand_test == idx) c.hand_test = n;
    c.ring_len--;
}

fn void ring_remove_test_node(ClockProCache* c, int idx)
{
    ht_remove(c, c.nodes[idx].key);
    ring_unlink(c, idx);
    free_node(c, idx);
    if (c.count_test > 0) c.count_test--;
    if (c.m_cold > 1) c.m_cold--;
}

fn void run_hand_test(ClockProCache* c)
{
    int guard = c.ring_len + 2;
    while (c.count_test > MAX_TEST && c.ring_len > 0 && guard > 0)
    {
        guard--;
        int cur = c.hand_test;
        c.hand_test = c.nodes[cur].next;
        if (c.nodes[cur].state == STATE_TEST)
        {
            ring_remove_test_node(c, cur);
        }
    }
}

fn void run_hand_hot(ClockProCache* c)
{
    int m_hot = CAP_M - c.m_cold;
    if (m_hot < 1) m_hot = 1;
    int guard = (c.ring_len * 2) + 4;
    while (c.count_hot > m_hot && c.ring_len > 0 && guard > 0)
    {
        guard--;
        int cur = c.hand_hot;
        c.hand_hot = c.nodes[cur].next;
        char st = c.nodes[cur].state;
        if (st == STATE_TEST)
        {
            ring_remove_test_node(c, cur);
        }
        else if (st == STATE_HOT)
        {
            if (c.nodes[cur].ref_bit != 0)
            {
                c.nodes[cur].ref_bit = 0;
            }
            else
            {
                c.nodes[cur].state = STATE_COLD;
                c.count_hot--;
                c.count_cold++;
                c.demotions++;
                if (c.hand_cold < 0) c.hand_cold = cur;
                break;
            }
        }
    }
}

fn void run_hand_cold(ClockProCache* c)
{
    int guard = (c.ring_len * 2) + 4;
    while (c.count_cold > 0 && c.ring_len > 0 && guard > 0)
    {
        guard--;
        int cur = c.hand_cold;
        c.hand_cold = c.nodes[cur].next;
        if (c.nodes[cur].state != STATE_COLD)
        {
            continue;
        }
        if (c.nodes[cur].ref_bit != 0)
        {
            c.nodes[cur].ref_bit = 0;
            c.nodes[cur].state = STATE_HOT;
            c.count_cold--;
            c.count_hot++;
            c.promotions++;
            int m_hot = CAP_M - c.m_cold;
            if (c.count_hot > m_hot)
            {
                run_hand_hot(c);
            }
        }
        else
        {
            c.nodes[cur].state = STATE_TEST;
            c.count_cold--;
            c.count_test++;
            c.evictions++;
            if (c.count_test > MAX_TEST)
            {
                run_hand_test(c);
            }
            return;
        }
    }
}

fn void ensure_resident_slot(ClockProCache* c)
{
    int guard = (CAP_M * 4) + 8;
    while ((c.count_hot + c.count_cold) >= CAP_M && guard > 0)
    {
        guard--;
        if (c.count_cold > 0)
        {
            run_hand_cold(c);
        }
        else
        {
            int saved_m = c.m_cold;
            if (c.m_cold < CAP_M - 1) c.m_cold++;
            run_hand_hot(c);
            c.m_cold = saved_m;
        }
    }
}

fn bool cache_access(ClockProCache* c, uint key)
{
    c.total_accesses++;
    int idx = ht_find(c, key);
    bool hit = false;

    if (idx >= 0)
    {
        char st = c.nodes[idx].state;
        if (st == STATE_HOT || st == STATE_COLD)
        {
            c.nodes[idx].ref_bit = 1;
            c.total_hits++;
            hit = true;
        }
        else if (st == STATE_TEST)
        {
            c.test_hits++;
            if (c.m_cold < CAP_M - 1) c.m_cold++;
            // Detach idx before ensure_resident_slot so hand sweeps cannot free or double-unlink it
            ring_unlink(c, idx);
            if (c.count_test > 0) c.count_test--;
            c.nodes[idx].state = STATE_FREE;
            ensure_resident_slot(c);
            c.nodes[idx].state = STATE_HOT;
            c.nodes[idx].ref_bit = 0;
            c.count_hot++;
            c.promotions++;
            ring_insert_before_hot(c, idx);
            int m_hot = CAP_M - c.m_cold;
            if (c.count_hot > m_hot)
            {
                run_hand_hot(c);
            }
        }
    }
    else
    {
        ensure_resident_slot(c);
        if (c.count_test >= MAX_TEST)
        {
            int extra = c.ring_len + 2;
            while (c.free_head < 0 && c.ring_len > 0 && extra > 0)
            {
                extra--;
                int cur = c.hand_test;
                c.hand_test = c.nodes[cur].next;
                if (c.nodes[cur].state == STATE_TEST)
                {
                    ring_remove_test_node(c, cur);
                    break;
                }
            }
        }
        int nidx = alloc_node(c);
        if (nidx < 0)
        {
            int extra = c.ring_len + 2;
            while (c.free_head < 0 && c.ring_len > 0 && extra > 0)
            {
                extra--;
                int cur = c.hand_test;
                c.hand_test = c.nodes[cur].next;
                if (c.nodes[cur].state == STATE_TEST)
                {
                    ring_remove_test_node(c, cur);
                    break;
                }
            }
            nidx = alloc_node(c);
        }
        if (nidx >= 0)
        {
            c.nodes[nidx].key = key;
            c.nodes[nidx].state = STATE_COLD;
            c.nodes[nidx].ref_bit = 0;
            c.count_cold++;
            ring_insert_before_hot(c, nidx);
            ht_insert(c, key, nidx);
        }
    }

    double sample = hit ? 1.0 : 0.0;
    c.ewma_hit_rate = (c.ewma_hit_rate * 0.992) + (sample * 0.008);
    return hit;
}
