module bm25;

import index;

@nogc nothrow:

enum uint TOP_K = 16;
enum uint MAX_Q_TERMS = 6;
enum uint NO_DOC = 0xFFFFFFFFu;

struct PostingsCursor
{
    @nogc nothrow:
    const(Posting)* list;
    uint len;
    uint pos;
    double idf;

    uint docId() const
    {
        return pos < len ? list[pos].docId : NO_DOC;
    }

    ushort tf() const
    {
        return pos < len ? list[pos].tf : 0;
    }

    void next()
    {
        if (pos < len) pos++;
    }

    // Galloping + binary search seek to first posting with docId >= target
    void seek(uint target)
    {
        if (pos >= len || list[pos].docId >= target) return;
        uint step = 1;
        uint lo = pos;
        uint hi = pos + step;
        while (hi < len && list[hi].docId < target)
        {
            lo = hi;
            step <<= 1;
            hi = pos + step;
        }
        if (hi > len) hi = len;
        while (lo < hi)
        {
            uint mid = lo + ((hi - lo) >> 1);
            if (list[mid].docId < target)
                lo = mid + 1;
            else
                hi = mid;
        }
        pos = lo;
    }
}

struct ScoredDoc
{
    double score;
    uint docId;
}

bool worseThan(ref const ScoredDoc a, ref const ScoredDoc b)
{
    if (a.score != b.score) return a.score < b.score;
    return a.docId > b.docId;
}

struct TopKHeap
{
    @nogc nothrow:
    ScoredDoc[TOP_K] items;
    uint size;

    void clear()
    {
        size = 0;
    }

    void push(double score, uint docId)
    {
        ScoredDoc cand = ScoredDoc(score, docId);
        if (size < TOP_K)
        {
            uint i = size++;
            items[i] = cand;
            while (i > 0)
            {
                uint p = (i - 1) >> 1;
                if (worseThan(items[i], items[p]))
                {
                    ScoredDoc tmp = items[i];
                    items[i] = items[p];
                    items[p] = tmp;
                    i = p;
                }
                else
                {
                    break;
                }
            }
        }
        else if (worseThan(items[0], cand))
        {
            items[0] = cand;
            uint i = 0;
            while (true)
            {
                uint l = (i << 1) + 1;
                uint r = l + 1;
                uint smallest = i;
                if (l < size && worseThan(items[l], items[smallest])) smallest = l;
                if (r < size && worseThan(items[r], items[smallest])) smallest = r;
                if (smallest == i) break;
                ScoredDoc tmp = items[i];
                items[i] = items[smallest];
                items[smallest] = tmp;
                i = smallest;
            }
        }
    }

    void sortDesc()
    {
        // Insertion sort descending for final K <= 16 output
        for (uint i = 1; i < size; i++)
        {
            ScoredDoc key = items[i];
            int j = cast(int)i - 1;
            while (j >= 0 && worseThan(items[j], key))
            {
                items[j + 1] = items[j];
                j--;
            }
            items[j + 1] = key;
        }
    }
}

void scoreDisjunctiveDAAT(
    const(InvertedIndex)* idx,
    const(uint)* queryTerms,
    uint numTerms,
    double k1,
    TopKHeap* heap,
    uint* docsScored)
{
    heap.clear();
    *docsScored = 0;
    if (numTerms == 0 || numTerms > MAX_Q_TERMS) return;

    PostingsCursor[MAX_Q_TERMS] cursors = void;
    for (uint i = 0; i < numTerms; i++)
    {
        const(TermEntry)* te = &idx.terms[queryTerms[i]];
        cursors[i].list = &idx.postings[te.offset];
        cursors[i].len = te.df;
        cursors[i].pos = 0;
        cursors[i].idf = te.idf;
    }

    double k1Plus1 = k1 + 1.0;

    while (true)
    {
        uint minDoc = NO_DOC;
        for (uint i = 0; i < numTerms; i++)
        {
            uint d = cursors[i].docId();
            if (d < minDoc) minDoc = d;
        }
        if (minDoc == NO_DOC) break;

        double score = 0.0;
        double norm = idx.docNorm[minDoc];
        for (uint i = 0; i < numTerms; i++)
        {
            if (cursors[i].docId() == minDoc)
            {
                double tf = cast(double)cursors[i].tf();
                score += cursors[i].idf * ((tf * k1Plus1) / (tf + norm));
                cursors[i].next();
            }
        }
        *docsScored += 1;
        heap.push(score, minDoc);
    }

    heap.sortDesc();
}

void scoreConjunctiveLeapfrog(
    const(InvertedIndex)* idx,
    const(uint)* queryTerms,
    uint numTerms,
    double k1,
    TopKHeap* heap,
    uint* docsMatched)
{
    heap.clear();
    *docsMatched = 0;
    if (numTerms == 0 || numTerms > MAX_Q_TERMS) return;

    PostingsCursor[MAX_Q_TERMS] cursors = void;
    for (uint i = 0; i < numTerms; i++)
    {
        const(TermEntry)* te = &idx.terms[queryTerms[i]];
        cursors[i].list = &idx.postings[te.offset];
        cursors[i].len = te.df;
        cursors[i].pos = 0;
        cursors[i].idf = te.idf;
        if (te.df == 0) return;
    }

    double k1Plus1 = k1 + 1.0;
    uint target = cursors[0].docId();
    uint idxCur = 1;
    uint matched = 1;

    while (true)
    {
        if (matched == numTerms)
        {
            double score = 0.0;
            double norm = idx.docNorm[target];
            for (uint i = 0; i < numTerms; i++)
            {
                double tf = cast(double)cursors[i].tf();
                score += cursors[i].idf * ((tf * k1Plus1) / (tf + norm));
                cursors[i].next();
            }
            *docsMatched += 1;
            heap.push(score, target);

            target = cursors[0].docId();
            if (target == NO_DOC) break;
            idxCur = 1;
            matched = 1;
            continue;
        }

        cursors[idxCur].seek(target);
        uint d = cursors[idxCur].docId();
        if (d == NO_DOC) break;
        if (d == target)
        {
            matched++;
            idxCur++;
            if (idxCur == numTerms) idxCur = 0;
        }
        else
        {
            target = d;
            matched = 1;
            idxCur++;
            if (idxCur == numTerms) idxCur = 0;
        }
    }

    heap.sortDesc();
}
