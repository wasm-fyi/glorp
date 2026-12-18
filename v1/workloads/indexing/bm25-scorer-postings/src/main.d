module main;

import index;
import bm25;

@nogc nothrow:

__gshared InvertedIndex g_index = void;

ulong fnv64(ulong h, ulong v)
{
    return (h ^ v) * 1099511628211UL;
}

extern (C) ulong benchmark()
{
    enum double K1 = 1.2;
    enum double B = 0.75;

    buildSyntheticIndex(&g_index, K1, B);

    ulong h = 14695981039346656037UL;
    h = fnv64(h, cast(ulong)g_index.totalPostings);

    TopKHeap heap = void;
    uint[MAX_Q_TERMS] qTerms = void;
    uint rng = 0x5EED_B325u;

    ulong totalScored = 0;
    ulong totalConj = 0;

    // 96 multi-term queries (disjunctive DAAT + conjunctive leapfrog for 2-3 term subsets)
    for (uint q = 0; q < 96; q++)
    {
        uint numT = 2u + (q % 4u); // 2..5 terms
        for (uint i = 0; i < numT; i++)
        {
            uint r = xorshift32(&rng);
            uint t = (r % 256u);
            // ensure distinct query terms
            for (uint p = 0; p < i; p++)
            {
                if (qTerms[p] == t)
                {
                    t = (t + 7u) % VOCAB_SIZE;
                }
            }
            qTerms[i] = t;
        }

        uint scored = 0;
        scoreDisjunctiveDAAT(&g_index, qTerms.ptr, numT, K1, &heap, &scored);
        totalScored += scored;
        h = fnv64(h, cast(ulong)heap.size);
        for (uint k = 0; k < heap.size; k++)
        {
            ulong qscore = cast(ulong)(heap.items[k].score * 1000000.0 + 0.5);
            h = fnv64(h, (cast(ulong)heap.items[k].docId << 32) ^ qscore);
        }

        uint conjTerms = numT > 3 ? 3 : numT;
        uint matched = 0;
        scoreConjunctiveLeapfrog(&g_index, qTerms.ptr, conjTerms, K1, &heap, &matched);
        totalConj += matched;
        h = fnv64(h, cast(ulong)matched);
        for (uint k = 0; k < heap.size; k++)
        {
            ulong qscore = cast(ulong)(heap.items[k].score * 1000000.0 + 0.5);
            h = fnv64(h, (cast(ulong)heap.items[k].docId << 32) ^ qscore);
        }
    }

    h = fnv64(h, totalScored);
    h = fnv64(h, totalConj);
    return h;
}
