module extsort;

import types;

extern(C) @nogc nothrow:

private bool tupleLess(ref const Tuple a, ref const Tuple b) {
    if (a.key != b.key) return a.key < b.key;
    return a.rowId < b.rowId;
}

private void insertionSort(Tuple* arr, size_t lo, size_t hi) {
    for (size_t i = lo + 1; i <= hi; i++) {
        Tuple key = arr[i];
        size_t j = i;
        while (j > lo && tupleLess(key, arr[j - 1])) {
            arr[j] = arr[j - 1];
            j--;
        }
        arr[j] = key;
    }
}

private void quicksortRange(Tuple* arr, size_t lo, size_t hi) {
    while (lo < hi) {
        if (hi - lo < 16) {
            insertionSort(arr, lo, hi);
            return;
        }
        size_t mid = lo + ((hi - lo) >> 1);
        // Median-of-three pivot
        if (tupleLess(arr[mid], arr[lo])) { auto t = arr[lo]; arr[lo] = arr[mid]; arr[mid] = t; }
        if (tupleLess(arr[hi], arr[lo]))  { auto t = arr[lo]; arr[lo] = arr[hi];  arr[hi] = t; }
        if (tupleLess(arr[hi], arr[mid])) { auto t = arr[mid]; arr[mid] = arr[hi]; arr[hi] = t; }

        Tuple pivot = arr[mid];
        size_t i = lo;
        size_t j = hi;
        while (i <= j) {
            while (tupleLess(arr[i], pivot)) i++;
            while (tupleLess(pivot, arr[j])) j--;
            if (i <= j) {
                Tuple tmp = arr[i];
                arr[i] = arr[j];
                arr[j] = tmp;
                i++;
                if (j == 0) break;
                j--;
            }
        }
        // Tail-recurse on smaller partition to bound stack depth
        if (j > lo && (j - lo) < (hi - i)) {
            quicksortRange(arr, lo, j);
            lo = i;
        } else {
            if (i < hi) quicksortRange(arr, i, hi);
            if (j <= lo) return;
            hi = j;
        }
    }
}

void sortIntoRuns(const(Tuple)* input, uint totalCount, RelationRuns* outRuns) {
    outRuns.numRuns = 0;
    uint offset = 0;
    while (offset < totalCount && outRuns.numRuns < MAX_RUNS) {
        uint take = totalCount - offset;
        if (take > RUN_CAP) take = RUN_CAP;
        RunSlab* slab = &outRuns.runs[outRuns.numRuns];
        slab.len = take;
        for (uint k = 0; k < take; k++) {
            slab.items[k] = input[offset + k];
        }
        if (take > 1) {
            quicksortRange(&slab.items[0], 0, take - 1);
        }
        outRuns.numRuns++;
        offset += take;
    }
}

struct HeapNode {
    Tuple tuple;
    uint  runIdx;
}

struct KWayMerger {
@nogc nothrow:
    RelationRuns* rel;
    uint[MAX_RUNS] pos;
    HeapNode[MAX_RUNS] heap;
    uint heapSize;

    void setup(RelationRuns* r) {
        rel = r;
        heapSize = 0;
        for (uint i = 0; i < rel.numRuns; i++) {
            pos[i] = 0;
            if (rel.runs[i].len > 0) {
                heap[heapSize] = HeapNode(rel.runs[i].items[0], i);
                pos[i] = 1;
                siftUp(heapSize);
                heapSize++;
            }
        }
    }

    bool hasNext() const {
        return heapSize > 0;
    }

    int peekKey() const {
        return heap[0].tuple.key;
    }

    bool next(Tuple* outTuple) {
        if (heapSize == 0) return false;
        HeapNode top = heap[0];
        *outTuple = top.tuple;

        uint r = top.runIdx;
        if (pos[r] < rel.runs[r].len) {
            heap[0] = HeapNode(rel.runs[r].items[pos[r]], r);
            pos[r]++;
            siftDown(0);
        } else {
            heapSize--;
            if (heapSize > 0) {
                heap[0] = heap[heapSize];
                siftDown(0);
            }
        }
        return true;
    }

    private void siftUp(uint idx) {
        uint cur = idx;
        while (cur > 0) {
            uint p = (cur - 1) >> 1;
            if (tupleLess(heap[cur].tuple, heap[p].tuple)) {
                HeapNode tmp = heap[cur];
                heap[cur] = heap[p];
                heap[p] = tmp;
                cur = p;
            } else {
                break;
            }
        }
    }

    private void siftDown(uint idx) {
        uint cur = idx;
        while (true) {
            uint left = (cur << 1) + 1;
            if (left >= heapSize) break;
            uint right = left + 1;
            uint smallest = left;
            if (right < heapSize && tupleLess(heap[right].tuple, heap[left].tuple)) {
                smallest = right;
            }
            if (tupleLess(heap[smallest].tuple, heap[cur].tuple)) {
                HeapNode tmp = heap[cur];
                heap[cur] = heap[smallest];
                heap[smallest] = tmp;
                cur = smallest;
            } else {
                break;
            }
        }
    }
}
