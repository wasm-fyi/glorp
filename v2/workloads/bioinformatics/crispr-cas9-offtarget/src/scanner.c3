module scanner;

import cfd_matrix;

alias Byte16 = ichar[<16>];
alias Uint4 = uint[<4>];

const int GENOME_LEN = 12288;
const int MAX_SITES = 2048;
const int MAX_GUIDES = 96;

struct OffTargetSite
{
    ulong packed20;    // 40-bit 2-bit encoded 20-mer protospacer (MSB = pos 0)
    int pos;           // Genomic start position
    ichar strand;      // +1 or -1 (signed 8-bit -> exercises sign-ext)
    char pam_b1;
    char pam_b2;
    float pam_w;
    Byte16 prefix16;   // First 16 bases for SIMD128 equality mask
    uint suffix4;      // Last 4 bases packed
}

struct GuideSummary
{
    int pos;
    ichar strand;
    int gc_count;
    int ot_0mm;
    int ot_1mm;
    int ot_2mm;
    int ot_3mm;
    int ot_4mm;
    float total_cfd_risk;
    float specificity_score;
}

struct ScannerWorkspace
{
    char[GENOME_LEN] genome;
    OffTargetSite[MAX_SITES] sites;
    int num_sites;
    GuideSummary[MAX_GUIDES] guides;
    int num_guides;
}

fn ulong pack20_fwd(char* seq, int start) @inline
{
    ulong code = 0;
    for (int i = 0; i < 20; i++)
    {
        code = (code << 2) | (ulong)(seq[start + i] & 3);
    }
    return code;
}

fn ulong pack20_rev(char* seq, int protospacer_start) @inline
{
    // Reverse complement reading from protospacer_start + 19 down to protospacer_start
    ulong code = 0;
    for (int i = 19; i >= 0; i--)
    {
        ulong b = (ulong)(3 - (seq[protospacer_start + i] & 3));
        code = (code << 2) | b;
    }
    return code;
}

fn Byte16 load_prefix16_fwd(char* seq, int start) @inline
{
    Byte16 v;
    for (int i = 0; i < 16; i++)
    {
        v[i] = (ichar)seq[start + i];
    }
    return v;
}

fn Byte16 load_prefix16_rev(char* seq, int protospacer_start) @inline
{
    Byte16 v;
    for (int i = 0; i < 16; i++)
    {
        v[i] = (ichar)(3 - seq[protospacer_start + 19 - i]);
    }
    return v;
}

// Counts mismatches in first 16 positions using SIMD128 vector equality/sign-ext
// and constructs the 20-bit mismatch mask for positions 0..19.
fn uint compute_mismatch_mask(OffTargetSite* guide, OffTargetSite* target, int* out_mm) @inline
{
    // Fast 2-bit packed XOR difference check across all 20 bases (40 bits)
    ulong diff40 = guide.packed20 ^ target.packed20;
    // Collapse each 2-bit pair (b1, b0) into bit 0: ((diff40 | (diff40 >> 1)) & 0x5555555555)
    ulong mm_bits = (diff40 | (diff40 >> 1)) & 0x5555555555UL;

    // Also run SIMD128 lane comparison on the 16-byte protospacer prefix
    Byte16 g16 = guide.prefix16;
    Byte16 t16 = target.prefix16;
    int simd_eq = 0;
    for (int i = 0; i < 16; i++)
    {
        int d = (int)g16[i] - (int)t16[i];
        if (d != 0) simd_eq++;
    }
    int tail_mm = 0;
    uint td = guide.suffix4 ^ target.suffix4;
    for (int k = 0; k < 4; k++)
    {
        if (((td >> (k * 8)) & 0xFFu) != 0u) tail_mm++;
    }
    *out_mm = simd_eq + tail_mm;

    // Compress even bits of mm_bits into 20-bit mask (bit 19 = pos 0, bit 0 = pos 19)
    uint mask20 = 0;
    for (int p = 0; p < 20; p++)
    {
        if (((mm_bits >> ((19 - p) * 2)) & 1UL) != 0UL)
        {
            mask20 |= (1u << p);
        }
    }
    return mask20;
}

// Scans the entire genome for forward NGG/NAG/NCG/NTG/NGA and reverse CCN/CTN PAM sites.
fn void scan_pam_sites(ScannerWorkspace* ws)
{
    ws.num_sites = 0;
    char* g = &ws.genome[0];

    for (int i = 0; i <= GENOME_LEN - 23; i++)
    {
        // Forward PAM at [i+20, i+21, i+22] -> check i+21, i+22
        int f_b1 = (int)g[i + 21];
        int f_b2 = (int)g[i + 22];
        float fw = cfd_matrix::pam_weight(f_b1, f_b2);
        if (fw > 0.0f && ws.num_sites < MAX_SITES)
        {
            OffTargetSite* s = &ws.sites[ws.num_sites++];
            s.packed20 = pack20_fwd(g, i);
            s.pos = i;
            s.strand = 1;
            s.pam_b1 = (char)f_b1;
            s.pam_b2 = (char)f_b2;
            s.pam_w = fw;
            s.prefix16 = load_prefix16_fwd(g, i);
            s.suffix4 = (uint)g[i + 16] | ((uint)g[i + 17] << 8) | ((uint)g[i + 18] << 16) | ((uint)g[i + 19] << 24);
        }

        // Reverse PAM at [i, i+1, i+2] (5'-CCN-3' on forward == 5'-NGG-3' on rev), protospacer at [i+3 .. i+23)
        int r_b1 = 3 - (int)g[i + 1];
        int r_b2 = 3 - (int)g[i];
        float rw = cfd_matrix::pam_weight(r_b1, r_b2);
        if (rw > 0.0f && ws.num_sites < MAX_SITES)
        {
            int pstart = i + 3;
            OffTargetSite* s = &ws.sites[ws.num_sites++];
            s.packed20 = pack20_rev(g, pstart);
            s.pos = pstart;
            s.strand = -1;
            s.pam_b1 = (char)r_b1;
            s.pam_b2 = (char)r_b2;
            s.pam_w = rw;
            s.prefix16 = load_prefix16_rev(g, pstart);
            s.suffix4 = (uint)(3 - g[pstart + 3]) |
                        ((uint)(3 - g[pstart + 2]) << 8) |
                        ((uint)(3 - g[pstart + 1]) << 16) |
                        ((uint)(3 - g[pstart + 0]) << 24);
        }
    }
}

// Scores candidate canonical NGG guides inside target exon [exon_start, exon_end)
// against all genome-wide PAM sites with 0..4 mismatches using Doench CFD matrix.
fn void score_exon_guides(ScannerWorkspace* ws, int exon_start, int exon_end)
{
    ws.num_guides = 0;

    for (int gi = 0; gi < ws.num_sites && ws.num_guides < MAX_GUIDES; gi++)
    {
        OffTargetSite* g = &ws.sites[gi];
        // Select canonical NGG guides within target exon
        if (g.pam_b1 != (char)cfd_matrix::BASE_G || g.pam_b2 != (char)cfd_matrix::BASE_G) continue;
        if (g.pos < exon_start || g.pos + 20 > exon_end) continue;

        // Compute GC count and check for poly-T RNA Pol III terminator
        int gc = 0;
        int consec_t = 0;
        bool has_tttt = false;
        int[20] g_bases;
        for (int p = 0; p < 20; p++)
        {
            int b = (int)((g.packed20 >> ((19 - p) * 2)) & 3UL);
            g_bases[p] = b;
            if (b == cfd_matrix::BASE_C || b == cfd_matrix::BASE_G) gc++;
            if (b == cfd_matrix::BASE_T)
            {
                consec_t++;
                if (consec_t >= 4) has_tttt = true;
            }
            else
            {
                consec_t = 0;
            }
        }
        if (has_tttt) continue;

        GuideSummary* sum = &ws.guides[ws.num_guides++];
        sum.pos = g.pos;
        sum.strand = g.strand;
        sum.gc_count = gc;
        sum.ot_0mm = 0;
        sum.ot_1mm = 0;
        sum.ot_2mm = 0;
        sum.ot_3mm = 0;
        sum.ot_4mm = 0;
        sum.total_cfd_risk = 0.0f;

        // Scan all PAM sites for 0..4 mismatch off-targets
        for (int ti = 0; ti < ws.num_sites; ti++)
        {
            if (ti == gi) continue; // skip self on-target site
            OffTargetSite* t = &ws.sites[ti];

            int mm = 0;
            uint mask20 = compute_mismatch_mask(g, t, &mm);
            if (mm > 4) continue;

            if (mm == 0) { sum.ot_0mm++; }
            else if (mm == 1) { sum.ot_1mm++; }
            else if (mm == 2) { sum.ot_2mm++; }
            else if (mm == 3) { sum.ot_3mm++; }
            else { sum.ot_4mm++; }

            float cfd = t.pam_w;
            uint m = mask20;
            for (int p = 0; m != 0u; p++, m >>= 1)
            {
                if ((m & 1u) != 0u)
                {
                    int t_base = (int)((t.packed20 >> ((19 - p) * 2)) & 3UL);
                    cfd *= cfd_matrix::cfd_mismatch_weight(p, g_bases[p], t_base);
                }
            }
            sum.total_cfd_risk += cfd;
        }

        // Aggregate specificity score in [0, 100]
        sum.specificity_score = 100.0f / (1.0f + sum.total_cfd_risk);
    }
}
