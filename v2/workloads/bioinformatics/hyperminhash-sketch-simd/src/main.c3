module main;
import hmh;

const int NUM_SAMPLES = 12;
const int GENOME_LEN = 7500;
const int KMER_K = 21;

HmhSketch[NUM_SAMPLES] g_sketches;
HmhSketch g_union_scratch;
HmhSketch[4] g_cohort_unions;
char[GENOME_LEN] g_seq_buf;
char[GENOME_LEN] g_core_island;

fn ulong fnv1a_u64(ulong h, ulong v) @inline
{
    for (int i = 0; i < 8; i++)
    {
        h ^= (v & 0xFFUL);
        h *= 1099511628211UL;
        v >>= 8;
    }
    return h;
}

fn void synthesize_dna(char* out, int len, ulong seed)
{
    ulong s = seed;
    for (int i = 0; i < len; i++)
    {
        s = hmh::splitmix64(s);
        out[i] = (char)(s & 3UL);
    }
}

fn void sketch_dna_sequence(HmhSketch* sk, char* seq, int len)
{
    const ulong MASK = (1UL << (KMER_K * 2)) - 1UL;
    const int SHIFT = (KMER_K - 1) * 2;
    ulong fwd = 0;
    ulong rev = 0;

    for (int i = 0; i < len; i++)
    {
        ulong b = (ulong)(seq[i] & 3);
        fwd = ((fwd << 2) | b) & MASK;
        rev = (rev >> 2) | ((b ^ 3UL) << SHIFT);
        if (i >= KMER_K - 1)
        {
            ulong canon = (fwd < rev) ? fwd : rev;
            hmh::sketch_add_kmer(sk, canon);
        }
    }
}

fn ulong benchmark() @export("benchmark")
{
    // Build a shared mobile genetic element (1800 bp) present across clusters
    synthesize_dna(&g_core_island[0], 1800, 0xCAFE123456789ABUL);

    // Build 4 parent clade templates, then derive 3 metagenomic samples per clade with mutations
    for (int clade = 0; clade < 4; clade++)
    {
        ulong base_seed = 0x1122334455667788UL + (ulong)clade * 0x9E3779B97F4A7C15UL;
        for (int sub = 0; sub < 3; sub++)
        {
            int idx = clade * 3 + sub;
            hmh::sketch_clear(&g_sketches[idx]);

            int sample_len = 5200 + sub * 950;
            synthesize_dna(&g_seq_buf[0], sample_len, base_seed);

            // Inject shared mobile genetic island in clades 0 and 1, and partial overlap in 2
            if (clade <= 1)
            {
                for (int j = 0; j < 1800; j++)
                {
                    g_seq_buf[800 + j] = g_core_island[j];
                }
            }
            else if (clade == 2)
            {
                for (int j = 0; j < 900; j++)
                {
                    g_seq_buf[1200 + j] = g_core_island[j];
                }
            }

            // Apply strain-level SNP divergence (~1%..4% depending on sub)
            ulong mut_seed = 0xA5A5A5A500000000UL + (ulong)idx * 0x517CC1B727220A95UL;
            int mut_rate_mod = 96 - sub * 24;
            for (int j = 0; j < sample_len; j++)
            {
                mut_seed = hmh::splitmix64(mut_seed);
                if ((mut_seed % (ulong)mut_rate_mod) == 0UL)
                {
                    g_seq_buf[j] = (char)((g_seq_buf[j] + 1 + (char)(mut_seed >> 8) % 3) & 3);
                }
            }

            sketch_dna_sequence(&g_sketches[idx], &g_seq_buf[0], sample_len);
        }
    }

    ulong h = 14695981039346656037UL;

    // Pairwise HyperMinHash Jaccard & Containment matrix
    for (int i = 0; i < NUM_SAMPLES; i++)
    {
        for (int j = i + 1; j < NUM_SAMPLES; j++)
        {
            HmhPairMetrics m = hmh::compare_sketches(&g_sketches[i], &g_sketches[j], &g_union_scratch);
            // Quantize metrics using saturating float-to-int conversion
            float[<4>] vf = {
                (float)(m.jaccard * 100000.0),
                (float)(m.contain_ab * 100000.0),
                (float)m.card_union,
                (float)m.card_a
            };
            int[<4>] vi = (int[<4>])vf;
            h = fnv1a_u64(h, (ulong)(uint)vi[0]);
            h = fnv1a_u64(h, (ulong)(uint)vi[1]);
            h = fnv1a_u64(h, (ulong)(uint)vi[2]);
            h = fnv1a_u64(h, (ulong)m.collisions);
        }
    }

    // Merge each clade's 3 samples into a pan-genome union sketch and estimate pan-genome size
    for (int clade = 0; clade < 4; clade++)
    {
        int base = clade * 3;
        hmh::sketch_merge_simd(&g_cohort_unions[clade], &g_sketches[base], &g_sketches[base + 1]);
        hmh::sketch_merge_simd(&g_cohort_unions[clade], &g_cohort_unions[clade], &g_sketches[base + 2]);
        double pan_card = hmh::estimate_cardinality(&g_cohort_unions[clade]);
        h = fnv1a_u64(h, (ulong)(long)(pan_card * 100.0));
    }

    return h;
}
