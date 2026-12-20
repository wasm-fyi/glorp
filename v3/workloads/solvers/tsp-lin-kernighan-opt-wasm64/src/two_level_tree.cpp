#include "two_level_tree.hpp"

namespace tsp {

int32_t TwoLevelTree::alloc_seg() {
    if (free_head_ >= 0) {
        int32_t s = free_head_;
        free_head_ = free_next_[s];
        return s;
    }
    return num_segs_++;
}

void TwoLevelTree::free_seg(int32_t s) {
    free_next_[s] = free_head_;
    free_head_ = s;
}

void TwoLevelTree::init(const int32_t *order, int32_t n) {
    n_ = n;
    num_segs_ = 0;
    free_head_ = -1;

    // Choose target segment size ~sqrt(N), clamped to [8, 24]
    int32_t b = 8;
    while (b * b < n && b < 24) ++b;
    bucket_target_ = b;

    int32_t nsegs = (n + b - 1) / b;
    if (nsegs < 2) nsegs = 1;

    int32_t pos = 0;
    for (int32_t s = 0; s < nsegs; ++s) {
        int32_t sid = alloc_seg();
        int32_t sz = (n - pos) / (nsegs - s);
        segs_[sid].rank = s;
        segs_[sid].size = sz;
        segs_[sid].reverse = 0;
        segs_[sid].next_seg = (s + 1) % nsegs;
        segs_[sid].prev_seg = (s + nsegs - 1) % nsegs;

        int32_t prev_c = -1;
        int32_t first_c = -1;
        for (int32_t r = 0; r < sz; ++r) {
            int32_t c = order[pos++];
            if (r == 0) first_c = c;
            nodes_[c].id = c;
            nodes_[c].rank = r;
            nodes_[c].seg = sid;
            nodes_[c].prev_raw = prev_c;
            nodes_[c].next_raw = -1;
            if (prev_c >= 0) nodes_[prev_c].next_raw = c;
            prev_c = c;
        }
        segs_[sid].first_raw = first_c;
        segs_[sid].last_raw = prev_c;
    }
    seg_head_ = 0;
}

int32_t TwoLevelTree::seg_first(int32_t s) const {
    return segs_[s].reverse ? segs_[s].last_raw : segs_[s].first_raw;
}

int32_t TwoLevelTree::seg_last(int32_t s) const {
    return segs_[s].reverse ? segs_[s].first_raw : segs_[s].last_raw;
}

int32_t TwoLevelTree::next(int32_t c) const {
    int32_t s = nodes_[c].seg;
    if (!segs_[s].reverse) {
        int32_t nxt = nodes_[c].next_raw;
        if (nxt >= 0) return nxt;
        return seg_first(segs_[s].next_seg);
    } else {
        int32_t prv = nodes_[c].prev_raw;
        if (prv >= 0) return prv;
        return seg_first(segs_[s].next_seg);
    }
}

int32_t TwoLevelTree::prev(int32_t c) const {
    int32_t s = nodes_[c].seg;
    if (!segs_[s].reverse) {
        int32_t prv = nodes_[c].prev_raw;
        if (prv >= 0) return prv;
        return seg_last(segs_[s].prev_seg);
    } else {
        int32_t nxt = nodes_[c].next_raw;
        if (nxt >= 0) return nxt;
        return seg_last(segs_[s].prev_seg);
    }
}

int32_t TwoLevelTree::cmp_nodes(int32_t u, int32_t v) const {
    int32_t su = nodes_[u].seg;
    int32_t sv = nodes_[v].seg;
    if (su != sv) {
        return (segs_[su].rank < segs_[sv].rank) ? -1 : 1;
    }
    if (u == v) return 0;
    if (!segs_[su].reverse) {
        return (nodes_[u].rank < nodes_[v].rank) ? -1 : 1;
    } else {
        return (nodes_[u].rank > nodes_[v].rank) ? -1 : 1;
    }
}

bool TwoLevelTree::between(int32_t a, int32_t b, int32_t c) const {
    if (b == a || b == c) return true;
    int32_t ac = cmp_nodes(a, c);
    int32_t ab = cmp_nodes(a, b);
    int32_t bc = cmp_nodes(b, c);
    if (ac < 0) {
        return (ab < 0 && bc < 0);
    }
    return (ab < 0 || bc < 0);
}

void TwoLevelTree::materialize_segment(int32_t s) {
    if (!segs_[s].reverse) return;
    int32_t cur = segs_[s].first_raw;
    int32_t old_first = cur;
    int32_t old_last = segs_[s].last_raw;
    int32_t r = segs_[s].size - 1;
    while (cur >= 0) {
        int32_t nxt = nodes_[cur].next_raw;
        nodes_[cur].next_raw = nodes_[cur].prev_raw;
        nodes_[cur].prev_raw = nxt;
        nodes_[cur].rank = r--;
        cur = nxt;
    }
    segs_[s].first_raw = old_last;
    segs_[s].last_raw = old_first;
    segs_[s].reverse = 0;
}

void TwoLevelTree::reindex_segment(int32_t s) {
    int32_t cur = segs_[s].first_raw;
    int32_t r = 0;
    int32_t last = -1;
    while (cur >= 0) {
        nodes_[cur].seg = s;
        nodes_[cur].rank = r++;
        last = cur;
        cur = nodes_[cur].next_raw;
    }
    segs_[s].size = r;
    segs_[s].last_raw = last;
}

void TwoLevelTree::split_before(int32_t c) {
    int32_t s = nodes_[c].seg;
    materialize_segment(s);
    if (segs_[s].first_raw == c) return;

    int32_t prev_c = nodes_[c].prev_raw;
    nodes_[prev_c].next_raw = -1;
    nodes_[c].prev_raw = -1;

    int32_t ns = alloc_seg();
    segs_[ns].reverse = 0;
    segs_[ns].first_raw = c;
    segs_[ns].last_raw = segs_[s].last_raw;
    segs_[s].last_raw = prev_c;

    // Insert ns right after s in circular segment list
    int32_t s_next = segs_[s].next_seg;
    segs_[ns].prev_seg = s;
    segs_[ns].next_seg = s_next;
    segs_[s].next_seg = ns;
    segs_[s_next].prev_seg = ns;

    reindex_segment(s);
    reindex_segment(ns);
}

void TwoLevelTree::split_after(int32_t c) {
    int32_t s = nodes_[c].seg;
    materialize_segment(s);
    if (segs_[s].last_raw == c) return;

    int32_t next_c = nodes_[c].next_raw;
    nodes_[c].next_raw = -1;
    nodes_[next_c].prev_raw = -1;

    int32_t ns = alloc_seg();
    segs_[ns].reverse = 0;
    segs_[ns].first_raw = next_c;
    segs_[ns].last_raw = segs_[s].last_raw;
    segs_[s].last_raw = c;

    int32_t s_next = segs_[s].next_seg;
    segs_[ns].prev_seg = s;
    segs_[ns].next_seg = s_next;
    segs_[s].next_seg = ns;
    segs_[s_next].prev_seg = ns;

    reindex_segment(s);
    reindex_segment(ns);
}

void TwoLevelTree::renumber_segments() {
    int32_t r = 0;
    int32_t cur = seg_head_;
    do {
        segs_[cur].rank = r++;
        cur = segs_[cur].next_seg;
    } while (cur != seg_head_);
}

void TwoLevelTree::coalesce_segments() {
    int32_t cur = seg_head_;
    int32_t guard = 0;
    while (guard < MAX_SEGS * 2) {
        int32_t nxt = segs_[cur].next_seg;
        if (nxt == seg_head_ && cur == seg_head_) break;
        if (nxt != cur && segs_[cur].size + segs_[nxt].size <= bucket_target_) {
            materialize_segment(cur);
            materialize_segment(nxt);
            int32_t tail = segs_[cur].last_raw;
            int32_t nhead = segs_[nxt].first_raw;
            nodes_[tail].next_raw = nhead;
            nodes_[nhead].prev_raw = tail;
            segs_[cur].last_raw = segs_[nxt].last_raw;

            int32_t nn = segs_[nxt].next_seg;
            segs_[cur].next_seg = nn;
            segs_[nn].prev_seg = cur;
            if (seg_head_ == nxt) seg_head_ = cur;
            reindex_segment(cur);
            free_seg(nxt);
            // Check cur again in case it can merge further
        } else {
            cur = nxt;
            if (cur == seg_head_) break;
        }
        ++guard;
    }
    renumber_segments();
}

void TwoLevelTree::flip(int32_t a, int32_t b) {
    if (a == b) return;
    // Count distance from a to b vs complement? Splitting + segment reversal is O(sqrt(N)) directly.
    split_before(a);
    split_after(b);

    int32_t sa = nodes_[a].seg;
    int32_t sb = nodes_[b].seg;

    if (sa == sb) {
        segs_[sa].reverse ^= 1;
        coalesce_segments();
        return;
    }

    // Check if the range [sa .. sb] spans the entire ring of segments
    int32_t before_sa = segs_[sa].prev_seg;
    int32_t after_sb = segs_[sb].next_seg;

    if (after_sb == sa) {
        // Full ring reversal: just reverse every segment's next/prev pointers and toggle reverse
        int32_t cur = sa;
        do {
            int32_t tmp = segs_[cur].next_seg;
            segs_[cur].next_seg = segs_[cur].prev_seg;
            segs_[cur].prev_seg = tmp;
            segs_[cur].reverse ^= 1;
            cur = tmp;
        } while (cur != sa);
        coalesce_segments();
        return;
    }

    // Reverse the segment chain [sa .. sb]
    int32_t cur = sa;
    while (true) {
        int32_t orig_next = segs_[cur].next_seg;
        int32_t orig_prev = segs_[cur].prev_seg;
        segs_[cur].next_seg = (cur == sa) ? after_sb : orig_prev;
        segs_[cur].prev_seg = (cur == sb) ? before_sa : orig_next;
        segs_[cur].reverse ^= 1;
        if (cur == sb) break;
        cur = orig_next;
    }
    segs_[before_sa].next_seg = sb;
    segs_[after_sb].prev_seg = sa;

    if (seg_head_ == sa || seg_head_ == sb) {
        // keep seg_head_ valid (it still points into active ring)
    }

    coalesce_segments();
}

void TwoLevelTree::extract(int32_t *out) const {
    int32_t cur = 0;
    for (int32_t i = 0; i < n_; ++i) {
        out[i] = cur;
        cur = next(cur);
    }
}

bool TwoLevelTree::verify() const {
    uint8_t seen[MAX_CITIES];
    for (int32_t i = 0; i < n_; ++i) seen[i] = 0;
    int32_t cur = 0;
    for (int32_t i = 0; i < n_; ++i) {
        if (cur < 0 || cur >= n_ || seen[cur]) return false;
        seen[cur] = 1;
        int32_t nxt = next(cur);
        if (prev(nxt) != cur) return false;
        cur = nxt;
    }
    return cur == 0;
}

} // namespace tsp
