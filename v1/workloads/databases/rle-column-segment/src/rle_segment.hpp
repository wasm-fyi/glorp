#ifndef RLE_SEGMENT_HPP
#define RLE_SEGMENT_HPP

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>

struct RleRun {
    int64_t  value;
    uint32_t start_row;
    uint32_t run_len;
};

struct RleAggResult {
    uint64_t count;
    int64_t  sum;
    int64_t  min_val;
    int64_t  max_val;
};

class RleColumnSegment {
public:
    RleColumnSegment();
    ~RleColumnSegment();

    bool build_from_column(const int64_t *values, uint32_t num_rows);
    void release();

    /* O(log R) random row access via binary search on start_row prefix offsets */
    bool lookup(uint32_t row_id, int64_t *out_val) const;

    /* Range materialization [row_lo, row_hi) */
    uint32_t scan_range(uint32_t row_lo, uint32_t row_hi, int64_t *out_vals) const;

    /* Compressed-domain predicate scans without full decompression */
    uint32_t filter_eq(int64_t target, uint32_t *out_rows, uint32_t max_out) const;
    uint32_t filter_between(int64_t lo_val, int64_t hi_val, uint32_t *out_rows, uint32_t max_out) const;

    /* Compressed-domain aggregation over runs matching [lo_val, hi_val] */
    RleAggResult aggregate_between(int64_t lo_val, int64_t hi_val) const;

    uint32_t num_runs() const { return run_count_; }
    uint32_t num_rows() const { return total_rows_; }
    const RleRun *runs() const { return runs_; }

private:
    uint32_t find_run_index(uint32_t row_id) const;

    RleRun  *runs_;
    uint32_t run_count_;
    uint32_t run_cap_;
    uint32_t total_rows_;
};

#endif /* RLE_SEGMENT_HPP */
