module hashtable;

import morsel;

const uint CUST_HT_CAP = 4096; // power of 2
const uint PROD_HT_CAP = 2048; // power of 2
const uint AGG_PARTITIONS = 8;
const uint AGG_PART_CAP = 64;  // 8 * 64 = 512 buckets
const uint BLOOM_WORDS = 64;   // 2048 bits

struct DimTable {
    int[morsel::DIM_CUST_ROWS] cust_key;
    int[morsel::DIM_CUST_ROWS] cust_tier;
    int[morsel::DIM_CUST_ROWS] cust_nation;
    uint cust_count;

    int[morsel::DIM_PROD_ROWS] prod_key;
    int[morsel::DIM_PROD_ROWS] prod_cat;
    int[morsel::DIM_PROD_ROWS] prod_brand;
    uint prod_count;
}

struct BuildHashTable {
    int[CUST_HT_CAP] cust_keys;
    ushort[CUST_HT_CAP] cust_rows;
    uint[BLOOM_WORDS] cust_bloom;

    int[PROD_HT_CAP] prod_keys;
    ushort[PROD_HT_CAP] prod_rows;
    uint[BLOOM_WORDS] prod_bloom;
}

struct AggBucket {
    uint group_key; // (cust_nation << 8) | prod_cat
    uint used;
    ulong count;
    long sum_revenue;
    long sum_qty;
    long min_price;
    long max_price;
}

struct AggSink {
    AggBucket[AGG_PART_CAP][AGG_PARTITIONS] parts;
    AggBucket[AGG_PARTITIONS * AGG_PART_CAP] merged;
    uint merged_count;
}

fn uint hash_i32(int k) {
    uint x = (uint)k * 0x9e3779b1u;
    x ^= x >> 16;
    x *= 0x85ebca6bu;
    x ^= x >> 13;
    return x;
}

fn void init_build_tables(DimTable* dim, BuildHashTable* ht, int min_cust_tier, int allowed_cat_mask) {
    for (uint i = 0; i < CUST_HT_CAP; i++) {
        ht.cust_keys[i] = -1;
        ht.cust_rows[i] = 0;
    }
    for (uint i = 0; i < PROD_HT_CAP; i++) {
        ht.prod_keys[i] = -1;
        ht.prod_rows[i] = 0;
    }
    for (uint i = 0; i < BLOOM_WORDS; i++) {
        ht.cust_bloom[i] = 0;
        ht.prod_bloom[i] = 0;
    }

    // Build filtered customer hash table + bloom prefilter
    for (uint r = 0; r < dim.cust_count; r++) {
        if (dim.cust_tier[r] < min_cust_tier) continue;
        int key = dim.cust_key[r];
        uint h = hash_i32(key);
        uint bit = h & 2047u;
        ht.cust_bloom[bit >> 5] |= (1u << (bit & 31u));
        uint slot = h & (CUST_HT_CAP - 1u);
        while (ht.cust_keys[slot] != -1) {
            slot = (slot + 1u) & (CUST_HT_CAP - 1u);
        }
        ht.cust_keys[slot] = key;
        ht.cust_rows[slot] = (ushort)r;
    }

    // Build filtered product hash table + bloom prefilter
    for (uint r = 0; r < dim.prod_count; r++) {
        int cat = dim.prod_cat[r];
        if (((uint)allowed_cat_mask & (1u << ((uint)cat & 15u))) == 0) continue;
        int key = dim.prod_key[r];
        uint h = hash_i32(key);
        uint bit = h & 2047u;
        ht.prod_bloom[bit >> 5] |= (1u << (bit & 31u));
        uint slot = h & (PROD_HT_CAP - 1u);
        while (ht.prod_keys[slot] != -1) {
            slot = (slot + 1u) & (PROD_HT_CAP - 1u);
        }
        ht.prod_keys[slot] = key;
        ht.prod_rows[slot] = (ushort)r;
    }
}

// Vectorized bloom-guided hash probe over surviving selection vector rows.
// Emits matched late-materialized (row_idx, cust_slot, prod_slot) without copying fact tuples.
fn void probe_morsel(
    morsel::FactMorselView* view,
    morsel::SelectionVec* sel,
    BuildHashTable* ht,
    morsel::ProbeMatches* out_m
) {
    uint n = sel.count;
    uint out_n = 0;

    // Process hashes in SIMD batches of 4 where possible
    uint i = 0;
    uint[<4>] v_mul1 = { 0x9e3779b1u, 0x9e3779b1u, 0x9e3779b1u, 0x9e3779b1u };
    uint[<4>] v_mul2 = { 0x85ebca6bu, 0x85ebca6bu, 0x85ebca6bu, 0x85ebca6bu };

    for (; i + 4 <= n; i += 4) {
        ushort r0 = sel.idx[i];
        ushort r1 = sel.idx[i + 1];
        ushort r2 = sel.idx[i + 2];
        ushort r3 = sel.idx[i + 3];

        uint[<4>] ck = { (uint)view.cust_key[r0], (uint)view.cust_key[r1], (uint)view.cust_key[r2], (uint)view.cust_key[r3] };
        uint[<4>] pk = { (uint)view.prod_key[r0], (uint)view.prod_key[r1], (uint)view.prod_key[r2], (uint)view.prod_key[r3] };

        uint[<4>] ch = ck * v_mul1;
        ch = ch ^ (ch >> 16);
        ch = ch * v_mul2;
        ch = ch ^ (ch >> 13);

        uint[<4>] ph = pk * v_mul1;
        ph = ph ^ (ph >> 16);
        ph = ph * v_mul2;
        ph = ph ^ (ph >> 13);

        ushort[4] rows = { r0, r1, r2, r3 };
        for (uint lane = 0; lane < 4; lane++) {
            ushort r = rows[lane];
            uint hc = ch[lane];
            uint hp = ph[lane];
            uint bc = hc & 2047u;
            uint bp = hp & 2047u;
            if ((ht.cust_bloom[bc >> 5] & (1u << (bc & 31u))) == 0) continue;
            if ((ht.prod_bloom[bp >> 5] & (1u << (bp & 31u))) == 0) continue;

            int ckey = view.cust_key[r];
            uint cslot = hc & (CUST_HT_CAP - 1u);
            bool cfound = false;
            ushort crow = 0;
            while (ht.cust_keys[cslot] != -1) {
                if (ht.cust_keys[cslot] == ckey) {
                    cfound = true;
                    crow = ht.cust_rows[cslot];
                    break;
                }
                cslot = (cslot + 1u) & (CUST_HT_CAP - 1u);
            }
            if (!cfound) continue;

            int pkey = view.prod_key[r];
            uint pslot = hp & (PROD_HT_CAP - 1u);
            bool pfound = false;
            ushort prow = 0;
            while (ht.prod_keys[pslot] != -1) {
                if (ht.prod_keys[pslot] == pkey) {
                    pfound = true;
                    prow = ht.prod_rows[pslot];
                    break;
                }
                pslot = (pslot + 1u) & (PROD_HT_CAP - 1u);
            }
            if (!pfound) continue;

            out_m.row_idx[out_n] = r;
            out_m.cust_slot[out_n] = crow;
            out_m.prod_slot[out_n] = prow;
            out_n++;
        }
    }

    for (; i < n; i++) {
        ushort r = sel.idx[i];
        int ckey = view.cust_key[r];
        uint hc = hash_i32(ckey);
        uint bc = hc & 2047u;
        if ((ht.cust_bloom[bc >> 5] & (1u << (bc & 31u))) == 0) continue;

        int pkey = view.prod_key[r];
        uint hp = hash_i32(pkey);
        uint bp = hp & 2047u;
        if ((ht.prod_bloom[bp >> 5] & (1u << (bp & 31u))) == 0) continue;

        uint cslot = hc & (CUST_HT_CAP - 1u);
        bool cfound = false;
        ushort crow = 0;
        while (ht.cust_keys[cslot] != -1) {
            if (ht.cust_keys[cslot] == ckey) {
                cfound = true;
                crow = ht.cust_rows[cslot];
                break;
            }
            cslot = (cslot + 1u) & (CUST_HT_CAP - 1u);
        }
        if (!cfound) continue;

        uint pslot = hp & (PROD_HT_CAP - 1u);
        bool pfound = false;
        ushort prow = 0;
        while (ht.prod_keys[pslot] != -1) {
            if (ht.prod_keys[pslot] == pkey) {
                pfound = true;
                prow = ht.prod_rows[pslot];
                break;
            }
            pslot = (pslot + 1u) & (PROD_HT_CAP - 1u);
        }
        if (!pfound) continue;

        out_m.row_idx[out_n] = r;
        out_m.cust_slot[out_n] = crow;
        out_m.prod_slot[out_n] = prow;
        out_n++;
    }

    out_m.count = out_n;
}

fn void agg_sink_reset(AggSink* sink) {
    for (uint p = 0; p < AGG_PARTITIONS; p++) {
        for (uint s = 0; s < AGG_PART_CAP; s++) {
            sink.parts[p][s].used = 0;
            sink.parts[p][s].group_key = 0;
            sink.parts[p][s].count = 0;
            sink.parts[p][s].sum_revenue = 0;
            sink.parts[p][s].sum_qty = 0;
            sink.parts[p][s].min_price = 0x7fffffffffffffffL;
            sink.parts[p][s].max_price = -0x7fffffffffffffffL;
        }
    }
    sink.merged_count = 0;
}

fn void agg_sink_consume(
    AggSink* sink,
    morsel::FactMorselView* view,
    DimTable* dim,
    morsel::ProbeMatches* m
) {
    uint n = m.count;
    for (uint i = 0; i < n; i++) {
        ushort r = m.row_idx[i];
        ushort crow = m.cust_slot[i];
        ushort prow = m.prod_slot[i];
        uint nation = (uint)dim.cust_nation[crow] & 0xFFu;
        uint cat = (uint)dim.prod_cat[prow] & 0xFFu;
        uint gkey = (nation << 8) | cat;

        uint h = hash_i32((int)gkey);
        uint part = h & (AGG_PARTITIONS - 1u);
        uint slot = (h >> 3) & (AGG_PART_CAP - 1u);

        while (sink.parts[part][slot].used != 0 && sink.parts[part][slot].group_key != gkey) {
            slot = (slot + 1u) & (AGG_PART_CAP - 1u);
        }
        AggBucket* b = &sink.parts[part][slot];
        if (b.used == 0) {
            b.used = 1;
            b.group_key = gkey;
        }
        long pr = (long)view.price[r];
        b.count++;
        b.sum_revenue += m.revenue[i];
        b.sum_qty += (long)view.qty[r];
        if (pr < b.min_price) b.min_price = pr;
        if (pr > b.max_price) b.max_price = pr;
    }
}

// Merge partitioned aggregate tables into a sorted dense array (by group_key)
fn void agg_sink_finalize(AggSink* sink) {
    uint cnt = 0;
    for (uint p = 0; p < AGG_PARTITIONS; p++) {
        for (uint s = 0; s < AGG_PART_CAP; s++) {
            if (sink.parts[p][s].used != 0) {
                sink.merged[cnt++] = sink.parts[p][s];
            }
        }
    }
    // Insertion sort by group_key for canonical output order
    for (uint i = 1; i < cnt; i++) {
        AggBucket key = sink.merged[i];
        int j = (int)i - 1;
        while (j >= 0 && sink.merged[(uint)j].group_key > key.group_key) {
            sink.merged[(uint)(j + 1)] = sink.merged[(uint)j];
            j--;
        }
        sink.merged[(uint)(j + 1)] = key;
    }
    sink.merged_count = cnt;
}
