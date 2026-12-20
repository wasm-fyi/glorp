#ifndef LK_TWO_LEVEL_TREE_HPP
#define LK_TWO_LEVEL_TREE_HPP

#include <stdint.h>

namespace tsp {

static constexpr int MAX_CITIES = 512;
static constexpr int MAX_SEGS = 256;

struct ClientNode {
    int32_t id;
    int32_t rank;     // position within segment in raw (non-reversed) order
    int32_t seg;      // parent segment index
    int32_t next_raw; // next city in raw segment order (-1 at segment end)
    int32_t prev_raw; // prev city in raw segment order (-1 at segment start)
};

struct SegmentNode {
    int32_t rank;
    int32_t size;
    int32_t reverse;  // 0 or 1 lazy flip flag
    int32_t first_raw;
    int32_t last_raw;
    int32_t next_seg;
    int32_t prev_seg;
};

/// Fredman-Johnson-McGeoch-Ostheimer Two-Level Tree tour representation.
/// Supports O(1) prev/next/between and O(sqrt(N)) sub-path flip.
class TwoLevelTree {
public:
    void init(const int32_t *order, int32_t n);

    int32_t size() const { return n_; }

    int32_t next(int32_t c) const;
    int32_t prev(int32_t c) const;

    /// Returns true if b lies strictly on the forward path from a to c (or if b == a || b == c).
    bool between(int32_t a, int32_t b, int32_t c) const;

    /// Reverses the directed sub-path [a .. b] along the tour.
    void flip(int32_t a, int32_t b);

    /// Extracts tour starting at city 0 into `out[0..n-1]`.
    void extract(int32_t *out) const;

    /// Verifies Hamiltonian cycle structural integrity (every city visited once, doubly-linked consistent).
    bool verify() const;

private:
    int32_t seg_first(int32_t s) const;
    int32_t seg_last(int32_t s) const;
    int32_t cmp_nodes(int32_t u, int32_t v) const;
    void materialize_segment(int32_t s);
    void reindex_segment(int32_t s);
    void split_before(int32_t c);
    void split_after(int32_t c);
    void renumber_segments();
    void coalesce_segments();
    int32_t alloc_seg();
    void free_seg(int32_t s);

    int32_t n_ = 0;
    int32_t seg_head_ = 0;
    int32_t num_segs_ = 0;
    int32_t bucket_target_ = 16;
    int32_t free_head_ = -1;
    ClientNode nodes_[MAX_CITIES];
    SegmentNode segs_[MAX_SEGS];
    int32_t free_next_[MAX_SEGS];
};

} // namespace tsp

#endif
