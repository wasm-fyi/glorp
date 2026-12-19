module types;

@nogc nothrow:

enum int KMER_W = 11;
enum int MAX_QUERY_LEN = 1024;
enum int MAX_SUBJECT_LEN = 8192;
enum int HASH_BUCKETS = 65536;
enum int HASH_MASK = HASH_BUCKETS - 1;
enum int NUM_DIAGS = MAX_QUERY_LEN + MAX_SUBJECT_LEN + 16;

// NCBI-BLAST style megablast/blastn scoring parameters
enum int SCORE_MATCH = 2;
enum int SCORE_MISMATCH = -3;
enum int GAP_OPEN = 5;
enum int GAP_EXTEND = 2;
enum int TWO_HIT_WINDOW = 40;
enum int X_DROP_UNGAPPED = 18;
enum int S_CUTOFF_UNGAPPED = 22;
enum int X_DROP_GAPPED = 32;
enum int S_CUTOFF_GAPPED = 36;

enum int MAX_UNGAPPED_HSPS = 256;
enum int MAX_GAPPED_HSPS = 128;

// Karlin-Altschul statistical parameters for (+2, -3, -5, -2)
enum double KA_LAMBDA = 0.625;
enum double KA_K = 0.41;
enum double LN2 = 0.69314718055994530942;

struct UngappedHSP {
    int qStart;
    int qEnd;
    int sStart;
    int sEnd;
    int qSeed;
    int sSeed;
    int score;
}

struct GappedHSP {
    int contigId;
    int qStart;
    int qEnd;
    int sStart;
    int sEnd;
    int rawScore;
    int matches;
    int mismatches;
    int gaps;
    double bitscore;
}

pragma(inline, true)
ulong fnv1a64(ulong h, ulong v) {
    h ^= v;
    h *= 1099511628211UL;
    return h;
}
