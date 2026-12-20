module index;

@nogc nothrow:

enum uint NUM_DOCS = 2048;
enum uint VOCAB_SIZE = 1024;
enum uint MAX_POSTINGS = 160000;
enum uint MAX_DOC_TERMS = 192;

struct Posting
{
    uint docId;
    ushort tf;
}

struct TermEntry
{
    uint offset;
    uint df;
    double idf;
}

struct InvertedIndex
{
    Posting[MAX_POSTINGS] postings;
    TermEntry[VOCAB_SIZE] terms;
    uint[NUM_DOCS] docLen;
    double[NUM_DOCS] docNorm;
    uint totalPostings;
    double avgdl;
}

uint xorshift32(uint* s)
{
    uint x = *s;
    x ^= x << 13;
    x ^= x >> 17;
    x ^= x << 5;
    *s = x;
    return x;
}

double ieeeLn(double x)
{
    if (x <= 0.0) return -1e9;
    union U { double d; ulong u; }
    U v = void;
    v.d = x;
    long exp = cast(long)((v.u >> 52) & 0x7FFUL) - 1023;
    v.u = (v.u & 0x000F_FFFF_FFFF_FFFFUL) | 0x3FF0_0000_0000_0000UL;
    double m = v.d;
    if (m > 1.4142135623730951)
    {
        m *= 0.5;
        exp += 1;
    }
    double u = (m - 1.0) / (m + 1.0);
    double u2 = u * u;
    double sum = u * (1.0 + u2 * (1.0 / 3.0 + u2 * (1.0 / 5.0 + u2 * (1.0 / 7.0 + u2 * (1.0 / 9.0 + u2 / 11.0)))));
    return 2.0 * sum + cast(double)exp * 0.6931471805599453;
}

void buildSyntheticIndex(InvertedIndex* idx, double k1, double b)
{
    for (uint t = 0; t < VOCAB_SIZE; t++)
    {
        idx.terms[t].offset = 0;
        idx.terms[t].df = 0;
        idx.terms[t].idf = 0.0;
    }
    idx.totalPostings = 0;

    uint[VOCAB_SIZE] writePos = 0;
    uint[VOCAB_SIZE] seenDoc = 0;
    uint[VOCAB_SIZE] docTf = 0;
    for (uint t = 0; t < VOCAB_SIZE; t++) seenDoc[t] = 0xFFFFFFFFu;

    uint rng = 0xB325_7F01u;
    ulong totalTokens = 0;

    // Pass 1: determine doc lengths and term document frequencies deterministically
    for (uint d = 0; d < NUM_DOCS; d++)
    {
        uint len = 18u + (xorshift32(&rng) % 140u);
        idx.docLen[d] = len;
        totalTokens += len;

        uint topic = d % 16u;
        for (uint j = 0; j < len; j++)
        {
            uint r = xorshift32(&rng);
            uint term;
            if ((r & 3u) == 0u)
            {
                // Topic-correlated terms
                term = (topic * 32u + ((r >> 2) % 48u)) % VOCAB_SIZE;
            }
            else
            {
                // Skewed Zipf-like selection using squared uniform -> low term IDs are frequent
                uint u1 = (r >> 4) & 1023u;
                uint u2 = (r >> 14) & 1023u;
                term = (u1 * u2) >> 10;
            }
            if (seenDoc[term] != d)
            {
                seenDoc[term] = d;
                idx.terms[term].df += 1;
            }
        }
    }

    uint offset = 0;
    for (uint t = 0; t < VOCAB_SIZE; t++)
    {
        idx.terms[t].offset = offset;
        writePos[t] = offset;
        offset += idx.terms[t].df;
    }
    idx.totalPostings = offset;

    double avgdl = cast(double)totalTokens / cast(double)NUM_DOCS;
    idx.avgdl = avgdl;

    for (uint t = 0; t < VOCAB_SIZE; t++)
    {
        double df = cast(double)idx.terms[t].df;
        double n = cast(double)NUM_DOCS;
        idx.terms[t].idf = ieeeLn((n - df + 0.5) / (df + 0.5) + 1.0);
    }

    for (uint d = 0; d < NUM_DOCS; d++)
    {
        double dl = cast(double)idx.docLen[d];
        idx.docNorm[d] = k1 * (1.0 - b + b * (dl / avgdl));
    }

    // Pass 2: replay exact same RNG stream to populate sorted postings per term
    for (uint t = 0; t < VOCAB_SIZE; t++) seenDoc[t] = 0xFFFFFFFFu;
    uint[MAX_DOC_TERMS] docTerms = void;
    rng = 0xB325_7F01u;

    for (uint d = 0; d < NUM_DOCS; d++)
    {
        uint len = 18u + (xorshift32(&rng) % 140u);
        uint topic = d % 16u;
        uint uniqueCnt = 0;

        for (uint j = 0; j < len; j++)
        {
            uint r = xorshift32(&rng);
            uint term;
            if ((r & 3u) == 0u)
            {
                term = (topic * 32u + ((r >> 2) % 48u)) % VOCAB_SIZE;
            }
            else
            {
                uint u1 = (r >> 4) & 1023u;
                uint u2 = (r >> 14) & 1023u;
                term = (u1 * u2) >> 10;
            }
            if (seenDoc[term] != d)
            {
                seenDoc[term] = d;
                docTf[term] = 1;
                docTerms[uniqueCnt++] = term;
            }
            else
            {
                docTf[term] += 1;
            }
        }

        for (uint k = 0; k < uniqueCnt; k++)
        {
            uint term = docTerms[k];
            uint wp = writePos[term];
            if (wp < MAX_POSTINGS)
            {
                idx.postings[wp].docId = d;
                idx.postings[wp].tf = cast(ushort)docTf[term];
                writePos[term] = wp + 1;
            }
        }
    }
}
