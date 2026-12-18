module heap;

enum size_t MAX_K = 32;

struct HeapItem {
    double dist2;
    uint id;
}

bool worseThan(const ref HeapItem a, const ref HeapItem b) @nogc nothrow pure {
    if (a.dist2 > b.dist2) return true;
    if (a.dist2 < b.dist2) return false;
    return a.id > b.id;
}

struct MaxHeap {
    HeapItem[MAX_K] items;
    size_t len;
    size_t k;

    void reset(size_t targetK) @nogc nothrow pure {
        len = 0;
        k = (targetK <= MAX_K) ? targetK : MAX_K;
    }

    double maxDist2() const @nogc nothrow pure {
        return items[0].dist2;
    }

    void tryPush(double dist2, uint id) @nogc nothrow pure {
        HeapItem cand = HeapItem(dist2, id);
        if (len < k) {
            size_t idx = len++;
            items[idx] = cand;
            while (idx > 0) {
                size_t p = (idx - 1) / 2;
                if (worseThan(items[idx], items[p])) {
                    HeapItem tmp = items[p];
                    items[p] = items[idx];
                    items[idx] = tmp;
                    idx = p;
                } else {
                    break;
                }
            }
        } else if (worseThan(items[0], cand)) {
            items[0] = cand;
            size_t idx = 0;
            while (true) {
                size_t largest = idx;
                size_t l = 2 * idx + 1;
                size_t r = 2 * idx + 2;
                if (l < len && worseThan(items[l], items[largest])) largest = l;
                if (r < len && worseThan(items[r], items[largest])) largest = r;
                if (largest == idx) break;
                HeapItem tmp = items[idx];
                items[idx] = items[largest];
                items[largest] = tmp;
                idx = largest;
            }
        }
    }

    void sortAscending() @nogc nothrow pure {
        for (size_t i = 0; i < len; i++) {
            for (size_t j = i + 1; j < len; j++) {
                if (worseThan(items[i], items[j])) {
                    HeapItem tmp = items[i];
                    items[i] = items[j];
                    items[j] = tmp;
                }
            }
        }
    }
}
