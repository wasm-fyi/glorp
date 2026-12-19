module codon_table;

extern(C) @nogc nothrow:

void* memcpy(void* dst, const(void)* src, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    const(ubyte)* s = cast(const(ubyte)*)src;
    for (size_t i = 0; i < n; i++) d[i] = s[i];
    return dst;
}

void* memset(void* dst, int c, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    ubyte v = cast(ubyte)c;
    for (size_t i = 0; i < n; i++) d[i] = v;
    return dst;
}

enum GeneticCode : ubyte {
    Standard = 1,
    VertebrateMito = 2,
}

// 2-bit DNA encoding: A=0, C=1, G=2, T=3, invalid=255
ubyte base_to_2bit(char b) {
    switch (b) {
        case 'A': case 'a': return 0;
        case 'C': case 'c': return 1;
        case 'G': case 'g': return 2;
        case 'T': case 't': return 3;
        default: return 255;
    }
}

char complement_base(char b) {
    switch (b) {
        case 'A': return 'T';
        case 'C': return 'G';
        case 'G': return 'C';
        case 'T': return 'A';
        default:  return 'N';
    }
}

// NCBI Translation Table 1 (Standard): indexed by (b0 << 4) | (b1 << 2) | b2, A=0,C=1,G=2,T=3
private __gshared immutable char[64] LUT_STANDARD = [
    // AA_          AC_          AG_          AT_
    'K','N','K','N', 'T','T','T','T', 'R','S','R','S', 'I','I','M','I',
    // CA_          CC_          CG_          CT_
    'Q','H','Q','H', 'P','P','P','P', 'R','R','R','R', 'L','L','L','L',
    // GA_          GC_          GG_          GT_
    'E','D','E','D', 'A','A','A','A', 'G','G','G','G', 'V','V','V','V',
    // TA_          TC_          TG_          TT_
    '*','Y','*','Y', 'S','S','S','S', '*','C','W','C', 'L','F','L','F'
];

// NCBI Translation Table 2 (Vertebrate Mitochondrial):
// AGA/AGG -> '*', ATA -> 'M', TGA -> 'W'
private __gshared immutable char[64] LUT_MITO = [
    // AA_          AC_          AG_          AT_
    'K','N','K','N', 'T','T','T','T', '*','S','*','S', 'M','I','M','I',
    // CA_          CC_          CG_          CT_
    'Q','H','Q','H', 'P','P','P','P', 'R','R','R','R', 'L','L','L','L',
    // GA_          GC_          GG_          GT_
    'E','D','E','D', 'A','A','A','A', 'G','G','G','G', 'V','V','V','V',
    // TA_          TC_          TG_          TT_
    '*','Y','*','Y', 'S','S','S','S', 'W','C','W','C', 'L','F','L','F'
];

char translate_codon_idx(uint idx, GeneticCode code) {
    if (idx >= 64) return 'X';
    return (code == GeneticCode.VertebrateMito) ? LUT_MITO[idx] : LUT_STANDARD[idx];
}

bool is_start_codon_idx(uint idx, GeneticCode code, bool allow_alt_starts) {
    // ATG = (0 << 4) | (3 << 2) | 2 = 14
    if (idx == 14) return true;
    if (code == GeneticCode.VertebrateMito) {
        // Table 2 starts: ATT (15), ATC (13), ATA (12), ATG (14), GTG (46)
        if (idx == 12 || idx == 13 || idx == 15 || idx == 46) return true;
    } else if (allow_alt_starts) {
        // Bacterial/alt starts: GTG (46), TTG (62)
        if (idx == 46 || idx == 62) return true;
    }
    return false;
}

// Kyte-Doolittle hydropathy scaled by 10
int kd_hydropathy_x10(char aa) {
    switch (aa) {
        case 'I': return 45;
        case 'V': return 42;
        case 'L': return 38;
        case 'F': return 28;
        case 'C': return 25;
        case 'M': return 19;
        case 'A': return 18;
        case 'G': return -4;
        case 'T': return -7;
        case 'S': return -8;
        case 'W': return -9;
        case 'Y': return -13;
        case 'P': return -16;
        case 'H': return -32;
        case 'E': return -35;
        case 'Q': return -35;
        case 'D': return -35;
        case 'N': return -35;
        case 'K': return -39;
        case 'R': return -45;
        default:  return 0;
    }
}
