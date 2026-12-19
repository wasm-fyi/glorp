module types;

extern(C) @nogc nothrow {
    ulong XXH64(const void* input, size_t length, ulong seed);
    void* memset(void* dst, int c, size_t n);
    void* memcpy(void* dst, const void* src, size_t n);
}

// Genome, Index, and RNA-seq Read Parameters (Memory64)
enum size_t GENOME_LEN       = 32_768;       // 32 KiB eukaryotic multi-gene genome
enum size_t KMER_K           = 8;            // 8-mer STAR SAi lookup prefix
enum size_t SAI_SIZE         = 1 << (2 * KMER_K); // 65,536 k-mer buckets
enum size_t NUM_GENES        = 24;
enum size_t MAX_EXONS_GENE   = 6;
enum size_t NUM_READS        = 768;
enum size_t READ_LEN         = 100;
enum size_t MAX_SEEDS_READ   = 128;
enum size_t MAX_WINDOWS_READ = 16;
enum size_t MAX_SJ_TABLE     = 1024;         // Power-of-2 open-addressed SJ table
enum int    MIN_INTRON_LEN   = 40;
enum int    MAX_INTRON_LEN   = 1_400;
enum int    WINDOW_BIN_SHIFT = 11;           // 2048 bp genomic seed clustering bins
enum int    MAX_MULTI_LOCI   = 12;

// 2-bit DNA alphabet: 0=A, 1=C, 2=G, 3=T, 4=N/sentinel
enum ubyte BASE_A = 0;
enum ubyte BASE_C = 1;
enum ubyte BASE_G = 2;
enum ubyte BASE_T = 3;
enum ubyte BASE_N = 4;

// Splice motif codes (matching STAR SJ.out.tab conventions)
enum ubyte MOTIF_NONCANON = 0;
enum ubyte MOTIF_GT_AG    = 1;
enum ubyte MOTIF_CT_AC    = 2;
enum ubyte MOTIF_GC_AG    = 3;
enum ubyte MOTIF_CT_GC    = 4;
enum ubyte MOTIF_AT_AC    = 5;
enum ubyte MOTIF_GT_AT    = 6;

struct Exon {
    uint start;
    uint len;
}

struct GeneModel {
    uint numExons;
    ubyte strand; // 0 = '+', 1 = '-'
    ubyte spliceType; // 0 = GT-AG, 1 = GC-AG, 2 = AT-AC
    Exon[MAX_EXONS_GENE] exons;
}

struct Seed {
    ushort readPos;    // Start offset on read (or revcomp read)
    ushort matchLen;   // MMP match length
    uint   genomePos;  // Start offset on forward reference genome
    ubyte  strand;     // 0 = forward read, 1 = reverse-complement read
    ubyte  isAnchor;   // 1 if unique / low-multiplicity anchor
    short  scoreBias;  // Signed 16-bit seed bonus (exercises sign-ext)
}

struct SpliceJunction {
    uint   intronStart; // First base of intron (0-based)
    uint   intronEnd;   // One past last base of intron (first base of next exon)
    ubyte  motif;       // MOTIF_* code
    ubyte  annotated;   // 1 if promoted for Pass-2 alignment
    ushort uniqueCount;
    ushort multiCount;
    ushort maxOverhang;
}

struct ReadAlignment {
    uint   genomeStart;
    uint   genomeEnd;
    int    score;
    ushort numMappedBases;
    ushort numMismatches;
    ubyte  strand;
    ubyte  numJunctions;
    ubyte  mapped;      // 0=unmapped, 1=unique, 2=multi
    ubyte  cigarLen;
    uint[4] sjStart;
    uint[4] sjEnd;
    ubyte[4] sjMotif;
    // Compact CIGAR: low 4 bits = op (0=M, 1=N, 2=I, 3=D, 4=S), upper 12 bits = len
    ushort[16] cigar;
}

struct AlignmentStats {
    uint uniqueMapped;
    uint multiMapped;
    uint unmapped;
    uint splicedReads;
    uint multiJunctionReads;
    uint canonicalGtAgHits;
    uint semiCanonGcAgHits;
    uint minorAtAcHits;
    uint novelSjCount;
    uint truthSjRecovered;
    long totalAlignScore;
}

// Deterministic SplitMix64 PRNG
@nogc nothrow ulong splitMix64(ref ulong state) {
    state += 0x9e3779b97f4a7c15UL;
    ulong z = state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

@nogc nothrow ubyte compBase(ubyte b) {
    return (b < 4) ? cast(ubyte)(3 - b) : BASE_N;
}

// Classify genomic intron donor..acceptor dinucleotides at [iStart, iEnd)
@nogc nothrow ubyte classifySpliceMotif(const ubyte* genome, uint iStart, uint iEnd) {
    if (iStart + 4 > iEnd || iEnd > GENOME_LEN) return MOTIF_NONCANON;
    ubyte d0 = genome[iStart];
    ubyte d1 = genome[iStart + 1];
    ubyte a0 = genome[iEnd - 2];
    ubyte a1 = genome[iEnd - 1];

    // Forward-strand canonical GT-AG
    if (d0 == BASE_G && d1 == BASE_T && a0 == BASE_A && a1 == BASE_G) return MOTIF_GT_AG;
    // Reverse-strand canonical CT-AC (revcomp of GT-AG)
    if (d0 == BASE_C && d1 == BASE_T && a0 == BASE_A && a1 == BASE_C) return MOTIF_CT_AC;
    // Semi-canonical GC-AG / CT-GC
    if (d0 == BASE_G && d1 == BASE_C && a0 == BASE_A && a1 == BASE_G) return MOTIF_GC_AG;
    if (d0 == BASE_C && d1 == BASE_T && a0 == BASE_G && a1 == BASE_C) return MOTIF_CT_GC;
    // Minor spliceosome AT-AC / GT-AT
    if (d0 == BASE_A && d1 == BASE_T && a0 == BASE_A && a1 == BASE_C) return MOTIF_AT_AC;
    if (d0 == BASE_G && d1 == BASE_T && a0 == BASE_A && a1 == BASE_T) return MOTIF_GT_AT;

    return MOTIF_NONCANON;
}

// Packed signed-byte motif score LUT (7 signed i8 entries in a u64 -> exercises sign-ext!)
//   0: -10 (0xF6), 1: +8, 2: +8, 3: +4, 4: +4, 5: +3, 6: +3
enum ulong MOTIF_SCORES_PACKED = 0x00030304040808F6UL;

@nogc nothrow int motifScoreSigned(ubyte motif) {
    uint shifted = cast(uint)((MOTIF_SCORES_PACKED >> (cast(uint)motif * 8u)) & 0xFFu);
    return cast(int)cast(byte)shifted;
}
