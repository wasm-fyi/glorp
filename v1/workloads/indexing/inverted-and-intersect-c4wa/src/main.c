int gallop_seek(int *arr, int lo, int hi, int target) {
    if (lo >= hi || arr[lo] >= target) return lo;
    int step = 1;
    int prev = lo;
    int curr = lo + step;
    for (; curr < hi && arr[curr] < target; ) {
        prev = curr;
        step = step << 1;
        curr = lo + step;
    }
    int r = (curr < hi) ? curr : hi;
    int l = prev + 1;
    for (; l < r; ) {
        int mid = l + ((r - l) >> 1);
        if (arr[mid] < target) l = mid + 1;
        else r = mid;
    }
    return l;
}

extern int benchmark() {
    int *a = (int *)1024;
    int *b = (int *)10240;
    int *c = (int *)19456;
    int na = 1536;
    int nb = 1536;
    int nc = 768;
    int seed = 314159265;
    int total_matches = 0;
    int doc_sum = 0;

    for (int round = 0; round < 10; round++) {
        int v = 1;
        for (int i = 0; i < na; i++) {
            seed = seed * 1664525 + 1013904223;
            v += 1 + ((seed >> 16) & 7);
            a[i] = v;
        }
        v = 1;
        for (int i = 0; i < nb; i++) {
            seed = seed * 1664525 + 1013904223;
            v += 1 + ((seed >> 16) & 7);
            b[i] = v;
        }
        v = 1;
        for (int i = 0; i < nc; i++) {
            seed = seed * 1664525 + 1013904223;
            v += 1 + ((seed >> 16) & 15);
            c[i] = v;
        }

        int ia = 0;
        int ib = 0;
        int ic = 0;
        for (; ia < na && ib < nb && ic < nc; ) {
            int va = a[ia];
            int vb = b[ib];
            int vc = c[ic];
            int mx = va;
            if (vb > mx) mx = vb;
            if (vc > mx) mx = vc;
            if (va == mx && vb == mx && vc == mx) {
                total_matches++;
                doc_sum = doc_sum * 33 + mx;
                ia++;
                ib++;
                ic++;
            } else {
                if (va < mx) ia = gallop_seek(a, ia, na, mx);
                if (vb < mx) ib = gallop_seek(b, ib, nb, mx);
                if (vc < mx) ic = gallop_seek(c, ic, nc, mx);
            }
        }
    }

    return doc_sum ^ (total_matches * 265443576);
}
