module segtree;

import tree;

const int SEG_CAP = 400000;
const long NEG_INF = -9000000000000000000;

long[SEG_CAP] seg_sum;
long[SEG_CAP] seg_max;
long[SEG_CAP] seg_lazy;
long[tree::MAX_N] base_arr;

fn long max_l(long a, long b) @inline {
    return a > b ? a : b;
}

fn void seg_pull(int node) @inline {
    int lc = node * 2;
    int rc = lc + 1;
    seg_sum[node] = seg_sum[lc] + seg_sum[rc];
    seg_max[node] = max_l(seg_max[lc], seg_max[rc]);
}

fn void seg_apply(int node, int l, int r, long val) @inline {
    long len = (long)(r - l + 1);
    seg_sum[node] += val * len;
    seg_max[node] += val;
    seg_lazy[node] += val;
}

fn void seg_push(int node, int l, int r) @inline {
    long lz = seg_lazy[node];
    if (lz != 0 && l < r) {
        int mid = l + ((r - l) >> 1);
        seg_apply(node * 2, l, mid, lz);
        seg_apply(node * 2 + 1, mid + 1, r, lz);
        seg_lazy[node] = 0;
    }
}

fn void seg_build(int node, int l, int r) {
    seg_lazy[node] = 0;
    if (l == r) {
        long v = base_arr[l];
        seg_sum[node] = v;
        seg_max[node] = v;
        return;
    }
    int mid = l + ((r - l) >> 1);
    seg_build(node * 2, l, mid);
    seg_build(node * 2 + 1, mid + 1, r);
    seg_pull(node);
}

fn void seg_range_add(int node, int l, int r, int ql, int qr, long delta) {
    if (ql <= l && r <= qr) {
        seg_apply(node, l, r, delta);
        return;
    }
    seg_push(node, l, r);
    int mid = l + ((r - l) >> 1);
    if (ql <= mid) seg_range_add(node * 2, l, mid, ql, qr, delta);
    if (qr > mid) seg_range_add(node * 2 + 1, mid + 1, r, ql, qr, delta);
    seg_pull(node);
}

fn long seg_query_sum(int node, int l, int r, int ql, int qr) {
    if (ql <= l && r <= qr) {
        return seg_sum[node];
    }
    seg_push(node, l, r);
    int mid = l + ((r - l) >> 1);
    long ans = 0;
    if (ql <= mid) ans += seg_query_sum(node * 2, l, mid, ql, qr);
    if (qr > mid) ans += seg_query_sum(node * 2 + 1, mid + 1, r, ql, qr);
    return ans;
}

fn long seg_query_max(int node, int l, int r, int ql, int qr) {
    if (ql <= l && r <= qr) {
        return seg_max[node];
    }
    seg_push(node, l, r);
    int mid = l + ((r - l) >> 1);
    long ans = NEG_INF;
    if (ql <= mid) ans = max_l(ans, seg_query_max(node * 2, l, mid, ql, qr));
    if (qr > mid) ans = max_l(ans, seg_query_max(node * 2 + 1, mid + 1, r, ql, qr));
    return ans;
}
