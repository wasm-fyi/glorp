module select;

struct Point2D {
    double x;
    double y;
    uint id;
}

int cmpPoint(const ref Point2D a, const ref Point2D b, int axis) @nogc nothrow pure {
    double av = (axis == 0) ? a.x : a.y;
    double bv = (axis == 0) ? b.x : b.y;
    if (av < bv) return -1;
    if (av > bv) return 1;
    double a2 = (axis == 0) ? a.y : a.x;
    double b2 = (axis == 0) ? b.y : b.x;
    if (a2 < b2) return -1;
    if (a2 > b2) return 1;
    if (a.id < b.id) return -1;
    if (a.id > b.id) return 1;
    return 0;
}

private void swapPts(Point2D* pts, size_t i, size_t j) @nogc nothrow pure {
    if (i == j) return;
    Point2D tmp = pts[i];
    pts[i] = pts[j];
    pts[j] = tmp;
}

private void insertionSort(Point2D* pts, size_t l, size_t r, int axis) @nogc nothrow pure {
    for (size_t i = l + 1; i <= r; i++) {
        Point2D key = pts[i];
        size_t j = i;
        while (j > l && cmpPoint(pts[j - 1], key, axis) > 0) {
            pts[j] = pts[j - 1];
            j--;
        }
        pts[j] = key;
    }
}

private size_t partitionPivot(Point2D* pts, size_t l, size_t r, size_t pivotIdx, int axis) @nogc nothrow pure {
    Point2D pivot = pts[pivotIdx];
    swapPts(pts, pivotIdx, r);
    size_t store = l;
    for (size_t i = l; i < r; i++) {
        if (cmpPoint(pts[i], pivot, axis) < 0) {
            swapPts(pts, store, i);
            store++;
        }
    }
    swapPts(pts, store, r);
    return store;
}

private size_t pivotMedianOfMedians(Point2D* pts, size_t l, size_t r, int axis) @nogc nothrow pure {
    size_t n = r - l + 1;
    if (n <= 5) {
        insertionSort(pts, l, r, axis);
        return l + n / 2;
    }
    size_t numGroups = 0;
    for (size_t i = l; i <= r; i += 5) {
        size_t subR = i + 4;
        if (subR > r) subR = r;
        insertionSort(pts, i, subR, axis);
        size_t medIdx = i + (subR - i) / 2;
        swapPts(pts, l + numGroups, medIdx);
        numGroups++;
    }
    size_t midGroup = numGroups / 2;
    return selectRange(pts, l, l + numGroups - 1, l + midGroup, axis);
}

size_t selectRange(Point2D* pts, size_t l, size_t r, size_t kIdx, int axis) @nogc nothrow pure {
    while (l < r) {
        if (r - l < 12) {
            insertionSort(pts, l, r, axis);
            return kIdx;
        }
        size_t pivotIdx = pivotMedianOfMedians(pts, l, r, axis);
        size_t pos = partitionPivot(pts, l, r, pivotIdx, axis);
        if (pos == kIdx) {
            return pos;
        } else if (kIdx < pos) {
            r = pos - 1;
        } else {
            l = pos + 1;
        }
    }
    return l;
}
