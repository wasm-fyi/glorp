module trypsin;

import aa_masses;

extern(C) @nogc nothrow:

struct TrypticPeptide {
    ushort protein_id;
    ushort start;
    ushort len;
    ubyte missed_cleavages;
    double neutral_mass;
}

// In-silico tryptic digestion: cleaves C-terminal to K or R unless followed by P (proline rule).
// Generates all peptides with 0..max_missed missed cleavages within [min_len, max_len].
uint digest_protein(
    const(char)* seq,
    uint prot_len,
    ushort protein_id,
    uint max_missed,
    uint min_len,
    uint max_len,
    bool fixed_cam_c,
    TrypticPeptide* out_peps,
    uint max_out
) {
    // Collect cleavage cut positions (1-based end indices).
    enum uint MAX_CUTS = 128;
    uint[MAX_CUTS] ends;
    uint n_cuts = 0;

    for (uint i = 0; i < prot_len; i++) {
        char c = seq[i];
        bool is_kr = (c == 'K' || c == 'R');
        bool next_p = (i + 1 < prot_len) && (seq[i + 1] == 'P');
        if ((is_kr && !next_p) || (i + 1 == prot_len)) {
            if (n_cuts < MAX_CUTS) {
                ends[n_cuts++] = i + 1;
            }
        }
    }

    uint count = 0;
    for (uint c_idx = 0; c_idx < n_cuts; c_idx++) {
        uint start = (c_idx == 0) ? 0 : ends[c_idx - 1];
        for (uint m = 0; m <= max_missed; m++) {
            uint end_idx = c_idx + m;
            if (end_idx >= n_cuts) break;
            uint end = ends[end_idx];
            uint plen = end - start;
            if (plen >= min_len && plen <= max_len) {
                if (count < max_out) {
                    TrypticPeptide tp;
                    tp.protein_id = protein_id;
                    tp.start = cast(ushort)start;
                    tp.len = cast(ushort)plen;
                    tp.missed_cleavages = cast(ubyte)m;
                    tp.neutral_mass = peptide_neutral_mass(seq + start, plen, fixed_cam_c);
                    out_peps[count++] = tp;
                }
            }
        }
    }
    return count;
}
