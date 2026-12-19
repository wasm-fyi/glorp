module history;

import math_pure;

const int HIST_CAP = 512;
const int HIST_MASK = 511;
const int MAX_BREAKS = 128;

struct HistEntry {
    double t;
    math_pure::Double4 y;
    math_pure::Double4 f;
}

struct HistoryRing {
    HistEntry[HIST_CAP] buf;
    int head;   // oldest valid logical index
    int count;  // number of stored points (<= HIST_CAP)
    double t0;
    double[MAX_BREAKS] breaks;
    int num_breaks;
    int next_break_idx;
}

fn void ring_init(HistoryRing* ring, double t0, math_pure::Double4 y0, math_pure::Double4 f0) {
    ring.head = 0;
    ring.count = 1;
    ring.t0 = t0;
    ring.buf[0].t = t0;
    ring.buf[0].y = y0;
    ring.buf[0].f = f0;
    ring.num_breaks = 0;
    ring.next_break_idx = 0;
}

fn void ring_push(HistoryRing* ring, double t, math_pure::Double4 y, math_pure::Double4 f) {
    int slot = (ring.head + ring.count) & HIST_MASK;
    if (ring.count == HIST_CAP) {
        ring.head = (ring.head + 1) & HIST_MASK;
    } else {
        ring.count++;
    }
    ring.buf[slot].t = t;
    ring.buf[slot].y = y;
    ring.buf[slot].f = f;
}

fn HistEntry* ring_at(HistoryRing* ring, int logical_idx) @inline {
    return &ring.buf[(ring.head + logical_idx) & HIST_MASK];
}

// Build propagated derivative discontinuity points up to order 3 from delays tau1, tau2 on [t0, t_end]
fn void build_discontinuities(HistoryRing* ring, double t0, double t_end, double tau1, double tau2) {
    double[MAX_BREAKS] raw;
    int n = 0;
    for (int i = 0; i <= 3; i++) {
        for (int j = 0; j <= 3 - i; j++) {
            if (i == 0 && j == 0) continue;
            if (j > 0 && tau2 <= 0.0) continue;
            double tb = t0 + (double)i * tau1 + (double)j * tau2;
            if (tb > t0 + 1e-12 && tb < t_end - 1e-12 && n < MAX_BREAKS) {
                raw[n++] = tb;
            }
        }
    }
    // Insertion sort
    for (int i = 1; i < n; i++) {
        double key = raw[i];
        int k = i - 1;
        while (k >= 0 && raw[k] > key) {
            raw[k + 1] = raw[k];
            k--;
        }
        raw[k + 1] = key;
    }
    // Deduplicate within 1e-9
    int out_n = 0;
    for (int i = 0; i < n; i++) {
        if (out_n == 0 || raw[i] - raw[out_n - 1] > 1e-9) {
            ring.breaks[out_n++] = raw[i];
        }
    }
    ring.num_breaks = out_n;
    ring.next_break_idx = 0;
}

// Binary search circular ring buffer and evaluate Hermite cubic interpolant at t_query
fn math_pure::Double4 ring_eval(HistoryRing* ring, double t_query) {
    int n = ring.count;
    if (n <= 1) return ring_at(ring, 0).y;

    HistEntry* oldest = ring_at(ring, 0);
    if (t_query <= oldest.t) {
        return oldest.y;
    }
    HistEntry* newest = ring_at(ring, n - 1);
    if (t_query >= newest.t) {
        // Hermite extrapolation if small overlap step queries slightly ahead of newest.t
        HistEntry* prev = ring_at(ring, n - 2);
        return math_pure::hermite_eval_simd(prev.y, prev.f, newest.y, newest.f, prev.t, newest.t, t_query);
    }

    int lo = 0;
    int hi = n - 2;
    while (lo <= hi) {
        int mid = (lo + hi) >> 1;
        HistEntry* e0 = ring_at(ring, mid);
        HistEntry* e1 = ring_at(ring, mid + 1);
        if (t_query < e0.t) {
            hi = mid - 1;
        } else if (t_query > e1.t) {
            lo = mid + 1;
        } else {
            return math_pure::hermite_eval_simd(e0.y, e0.f, e1.y, e1.f, e0.t, e1.t, t_query);
        }
    }
    return newest.y;
}
