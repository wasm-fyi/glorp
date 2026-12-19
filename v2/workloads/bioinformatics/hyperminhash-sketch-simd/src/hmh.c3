module hmh;

const int P_BITS = 10;
const int NUM_BUCKETS = 1 << P_BITS; // 1024
const int B_BITS = 10;
const ushort TAG_MASK = (1 << B_BITS) - 1; // 0x3FF

struct HmhSketch
{
    ushort[NUM_BUCKETS] buckets; // (rho << 10) | (TAG_MASK - tag), 0 = empty
}

struct HmhPairMetrics
{
    double card_a;
    double card_b;
    double card_union;
    double jaccard;
    double contain_ab;
    uint collisions;
}

fn ulong splitmix64(ulong x) @inline
{
    x += 0x9e3779b97f4a7c15UL;
    x = (x ^ (x >> 30)) * 0xbf58476d1ce4e5b9UL;
    x = (x ^ (x >> 27)) * 0x94d049bb133111ebUL;
    return x ^ (x >> 31);
}

fn uint clz64(ulong x) @inline
{
    if (x == 0UL) return 64;
    uint n = 0;
    if ((x >> 32) == 0UL) { n += 32; x <<= 32; }
    if ((x >> 48) == 0UL) { n += 16; x <<= 16; }
    if ((x >> 56) == 0UL) { n += 8;  x <<= 8;  }
    if ((x >> 60) == 0UL) { n += 4;  x <<= 4;  }
    if ((x >> 62) == 0UL) { n += 2;  x <<= 2;  }
    if ((x >> 63) == 0UL) { n += 1; }
    return n;
}

fn double ln_pure(double x)
{
    if (x <= 0.0) return -100.0;
    int exp2 = 0;
    while (x >= 2.0) { x *= 0.5; exp2 += 1; }
    while (x < 1.0) { x *= 2.0; exp2 -= 1; }
    double y = (x - 1.0) / (x + 1.0);
    double y2 = y * y;
    double s = 2.0 * y * (1.0 + y2 * (1.0 / 3.0 + y2 * (1.0 / 5.0 + y2 * (1.0 / 7.0 + y2 * (1.0 / 9.0 + y2 / 11.0)))));
    const double LN2 = 0.69314718055994530942;
    return s + (double)exp2 * LN2;
}

fn double pow2_neg(int rho)
{
    double v = 1.0;
    for (int i = 0; i < rho; i++) v *= 0.5;
    return v;
}

fn double exp_pure(double x)
{
    const double INV_LN2 = 1.44269504088896340736;
    const double LN2 = 0.69314718055994530942;
    if (x < -80.0) return 0.0;
    if (x > 80.0) x = 80.0;
    int k = (int)(x * INV_LN2);
    if (x < 0.0) k -= 1;
    double r = x - (double)k * LN2;
    double er = 1.0 + r * (1.0 + r * (0.5 + r * (1.0 / 6.0 + r * (1.0 / 24.0 + r * (1.0 / 120.0 + r / 720.0)))));
    double scale = 1.0;
    while (k > 0) { scale *= 2.0; k -= 1; }
    while (k < 0) { scale *= 0.5; k += 1; }
    return er * scale;
}

fn void sketch_clear(HmhSketch* s)
{
    for (int i = 0; i < NUM_BUCKETS; i++)
    {
        s.buckets[i] = 0;
    }
}

fn void sketch_add_kmer(HmhSketch* s, ulong canonical_kmer) @inline
{
    ulong h1 = splitmix64(canonical_kmer);
    ulong h2 = splitmix64(h1 ^ 0x517cc1b727220a95UL);
    uint idx = (uint)(h1 >> (64 - P_BITS));
    ulong rem = (h1 << P_BITS) | (1UL << (P_BITS - 1));
    uint rho = clz64(rem) + 1;
    if (rho > 63) rho = 63;
    ushort tag = (ushort)(h2 & (ulong)TAG_MASK);
    ushort packed = (ushort)((rho << B_BITS) | (uint)(TAG_MASK - tag));
    if (packed > s.buckets[idx])
    {
        s.buckets[idx] = packed;
    }
}

// SIMD128 merge: dst[i] = max(a[i], b[i]) across 8 ushort lanes per iteration
fn void sketch_merge_simd(HmhSketch* dst, HmhSketch* a, HmhSketch* b) @noinline
{
    for (int i = 0; i < NUM_BUCKETS; i += 8)
    {
        ushort[<8>] va = *(ushort[<8>]*)&a.buckets[i];
        ushort[<8>] vb = *(ushort[<8>]*)&b.buckets[i];
        *(ushort[<8>]*)&dst.buckets[i] = $$max(va, vb);
    }
}

// SIMD128 collision counter: counts buckets where a[i] == b[i] && a[i] != 0
fn uint count_collisions_simd(HmhSketch* a, HmhSketch* b) @noinline
{
    uint total = 0;
    ushort[<8>] zero = { 0, 0, 0, 0, 0, 0, 0, 0 };
    for (int i = 0; i < NUM_BUCKETS; i += 8)
    {
        ushort[<8>] va = *(ushort[<8>]*)&a.buckets[i];
        ushort[<8>] vb = *(ushort[<8>]*)&b.buckets[i];
        bool[<8>] eq = $$veccompeq(va, vb);
        bool[<8>] nz = $$veccompne(va, zero);
        for (int k = 0; k < 8; k++)
        {
            if (eq[k] && nz[k]) total += 1;
        }
    }
    return total;
}

fn double estimate_cardinality(HmhSketch* s)
{
    // alpha_m for m = 1024: 0.7213 / (1 + 1.079 / m)
    const double M = (double)NUM_BUCKETS;
    const double ALPHA_M = 0.7213 / (1.0 + 1.079 / M);

    double inv_sum = 0.0;
    int zeros = 0;
    for (int i = 0; i < NUM_BUCKETS; i++)
    {
        int rho = (int)(s.buckets[i] >> B_BITS);
        if (rho == 0) zeros += 1;
        inv_sum += pow2_neg(rho);
    }

    double est = ALPHA_M * M * M / inv_sum;
    if (est <= 2.5 * M && zeros > 0)
    {
        est = M * ln_pure(M / (double)zeros);
    }
    return est;
}

// Yu & Weber HyperMinHash expected false collision correction
fn double expected_random_collisions(double card_a, double card_b)
{
    const double M = (double)NUM_BUCKETS;
    double n = (card_a > card_b) ? card_a : card_b;
    double x = (card_a < card_b) ? card_a : card_b;
    if (x < 1.0) return 0.0;
    // Probability a bucket matches by chance across 2^B tags & HLL registers
    double p_empty_b = exp_pure(-x / M);
    double p_empty_a = exp_pure(-n / M);
    double occupied_both = (1.0 - p_empty_a) * (1.0 - p_empty_b);
    double scale = 1.0 / (double)(1 << B_BITS);
    // Expected collisions from unequal cardinalities scale inversely with 2^B * log factor
    double ratio = x / (n + 1.0);
    return M * occupied_both * scale * (0.28 + 0.14 * ratio);
}

fn HmhPairMetrics compare_sketches(HmhSketch* a, HmhSketch* b, HmhSketch* scratch_union)
{
    sketch_merge_simd(scratch_union, a, b);
    uint raw_coll = count_collisions_simd(a, b);
    double card_a = estimate_cardinality(a);
    double card_b = estimate_cardinality(b);
    double card_u = estimate_cardinality(scratch_union);

    double exp_false = expected_random_collisions(card_a, card_b);
    double adj_coll = (double)raw_coll - exp_false;
    if (adj_coll < 0.0) adj_coll = 0.0;

    // Count non-empty buckets in union
    int union_nz = 0;
    for (int i = 0; i < NUM_BUCKETS; i++)
    {
        if (scratch_union.buckets[i] != 0) union_nz += 1;
    }

    double jacc = (union_nz > 0) ? (adj_coll / (double)union_nz) : 0.0;
    if (jacc > 1.0) jacc = 1.0;

    double inter = jacc * card_u;
    double contain = (card_a > 1.0) ? (inter / card_a) : 0.0;
    if (contain > 1.0) contain = 1.0;

    return { card_a, card_b, card_u, jacc, contain, raw_coll };
}
