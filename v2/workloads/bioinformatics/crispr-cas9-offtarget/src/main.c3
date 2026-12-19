module main;

import scanner;

ScannerWorkspace g_ws;

fn ulong splitmix64(ulong* state) @inline
{
    *state += 0x9e3779b97f4a7c15UL;
    ulong z = *state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

fn ulong fnv64(ulong h, ulong v) @inline
{
    return (h ^ v) * 1099511628211UL;
}

fn void synth_genome_locus(ScannerWorkspace* ws)
{
    ulong rng = 0xC91599CA59000001UL;
    for (int i = 0; i < scanner::GENOME_LEN; i++)
    {
        ws.genome[i] = (char)(splitmix64(&rng) & 3UL);
    }

    // Target exon window at [1024 .. 2304): plant realistic paralogous copies across
    // the locus with 1-4 SNPs + canonical/non-canonical PAMs to exercise CFD scoring
    const int EXON_START = 1024;
    const int EXON_LEN = 1280;
    const int[5] PARALOG_OFFSETS = { 2800, 4600, 6800, 8900, 10600 };

    for (int p = 0; p < 5; p++)
    {
        int dst = PARALOG_OFFSETS[p];
        for (int i = 0; i < EXON_LEN && dst + i < scanner::GENOME_LEN; i++)
        {
            char base = ws.genome[EXON_START + i];
            ulong r = splitmix64(&rng);
            // Mutate ~6-14% of bases so guides see rich 0..4 mismatch off-targets
            if ((int)(r % 100UL) < (6 + p * 2))
            {
                base = (char)(((int)base + 1 + (int)((r >> 8) & 2UL)) & 3);
            }
            ws.genome[dst + i] = base;
        }
    }
}

fn ulong benchmark() @export("benchmark")
{
    synth_genome_locus(&g_ws);
    scanner::scan_pam_sites(&g_ws);
    scanner::score_exon_guides(&g_ws, 1024, 2304);

    ulong h = 14695981039346656037UL;
    h = fnv64(h, (ulong)g_ws.num_sites);
    h = fnv64(h, (ulong)g_ws.num_guides);

    for (int i = 0; i < g_ws.num_guides; i++)
    {
        GuideSummary* g = &g_ws.guides[i];
        h = fnv64(h, (ulong)g.pos);
        h = fnv64(h, (ulong)(long)g.strand); // sign-ext check
        h = fnv64(h, (ulong)g.gc_count);
        h = fnv64(h, (ulong)g.ot_0mm);
        h = fnv64(h, (ulong)g.ot_1mm);
        h = fnv64(h, (ulong)g.ot_2mm);
        h = fnv64(h, (ulong)g.ot_3mm);
        h = fnv64(h, (ulong)g.ot_4mm);
        uint q_risk = (uint)(g.total_cfd_risk * 10000.0f);
        uint q_spec = (uint)(g.specificity_score * 1000.0f);
        h = fnv64(h, (ulong)q_risk);
        h = fnv64(h, (ulong)q_spec);
    }

    return h;
}
