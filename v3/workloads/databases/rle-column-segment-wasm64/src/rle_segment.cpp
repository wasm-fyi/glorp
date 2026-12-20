#include "rle_segment.hpp"
#include "glorp_shim.h"

RleColumnSegment::RleColumnSegment()
    : runs_(nullptr), run_count_(0), run_cap_(0), total_rows_(0) {}

RleColumnSegment::~RleColumnSegment() {
    release();
}

void RleColumnSegment::release() {
    if (runs_) {
        glorp_free(runs_);
        runs_ = nullptr;
    }
    run_count_ = 0;
    run_cap_ = 0;
    total_rows_ = 0;
}

bool RleColumnSegment::build_from_column(const int64_t *values, uint32_t num_rows) {
    release();
    if (!values || num_rows == 0) return false;

    /* Pass 1: count distinct runs so we allocate exact capacity */
    uint32_t runs_needed = 1u;
    for (uint32_t i = 1u; i < num_rows; i++) {
        if (values[i] != values[i - 1u]) {
            runs_needed++;
        }
    }

    runs_ = (RleRun *)glorp_malloc((size_t)runs_needed * sizeof(RleRun));
    if (!runs_) return false;
    run_cap_ = runs_needed;
    total_rows_ = num_rows;

    /* Pass 2: emit (value, start_row, run_len) triplets */
    uint32_t r_idx = 0u;
    uint32_t start = 0u;
    int64_t cur_val = values[0];

    for (uint32_t i = 1u; i < num_rows; i++) {
        if (values[i] != cur_val) {
            runs_[r_idx++] = RleRun{cur_val, start, i - start};
            cur_val = values[i];
            start = i;
        }
    }
    runs_[r_idx++] = RleRun{cur_val, start, num_rows - start};
    run_count_ = r_idx;
    return true;
}

uint32_t RleColumnSegment::find_run_index(uint32_t row_id) const {
    uint32_t lo = 0u;
    uint32_t hi = run_count_;
    /* Binary search: find largest index i with runs_[i].start_row <= row_id */
    while (lo + 1u < hi) {
        uint32_t mid = lo + ((hi - lo) >> 1);
        if (runs_[mid].start_row <= row_id) {
            lo = mid;
        } else {
            hi = mid;
        }
    }
    return lo;
}

bool RleColumnSegment::lookup(uint32_t row_id, int64_t *out_val) const {
    if (row_id >= total_rows_ || run_count_ == 0u) return false;
    uint32_t idx = find_run_index(row_id);
    *out_val = runs_[idx].value;
    return true;
}

uint32_t RleColumnSegment::scan_range(uint32_t row_lo, uint32_t row_hi, int64_t *out_vals) const {
    if (row_lo >= row_hi || row_lo >= total_rows_ || run_count_ == 0u) return 0u;
    if (row_hi > total_rows_) row_hi = total_rows_;

    uint32_t idx = find_run_index(row_lo);
    uint32_t written = 0u;
    uint32_t pos = row_lo;

    while (idx < run_count_ && pos < row_hi) {
        const RleRun &r = runs_[idx];
        uint32_t run_end = r.start_row + r.run_len;
        uint32_t take_end = (run_end < row_hi) ? run_end : row_hi;
        uint32_t n = take_end - pos;
        for (uint32_t k = 0u; k < n; k++) {
            out_vals[written++] = r.value;
        }
        pos = take_end;
        idx++;
    }
    return written;
}

uint32_t RleColumnSegment::filter_eq(int64_t target, uint32_t *out_rows, uint32_t max_out) const {
    uint32_t count = 0u;
    for (uint32_t i = 0u; i < run_count_; i++) {
        if (runs_[i].value == target) {
            uint32_t base = runs_[i].start_row;
            uint32_t len = runs_[i].run_len;
            for (uint32_t k = 0u; k < len && count < max_out; k++) {
                out_rows[count++] = base + k;
            }
        }
    }
    return count;
}

uint32_t RleColumnSegment::filter_between(int64_t lo_val, int64_t hi_val, uint32_t *out_rows, uint32_t max_out) const {
    uint32_t count = 0u;
    for (uint32_t i = 0u; i < run_count_; i++) {
        int64_t v = runs_[i].value;
        if (v >= lo_val && v <= hi_val) {
            uint32_t base = runs_[i].start_row;
            uint32_t len = runs_[i].run_len;
            for (uint32_t k = 0u; k < len && count < max_out; k++) {
                out_rows[count++] = base + k;
            }
        }
    }
    return count;
}

RleAggResult RleColumnSegment::aggregate_between(int64_t lo_val, int64_t hi_val) const {
    RleAggResult res{0ULL, 0LL, INT64_MAX, INT64_MIN};
    for (uint32_t i = 0u; i < run_count_; i++) {
        int64_t v = runs_[i].value;
        if (v >= lo_val && v <= hi_val) {
            uint64_t len = (uint64_t)runs_[i].run_len;
            res.count += len;
            res.sum += v * (int64_t)len;
            if (v < res.min_val) res.min_val = v;
            if (v > res.max_val) res.max_val = v;
        }
    }
    if (res.count == 0ULL) {
        res.min_val = 0;
        res.max_val = 0;
    }
    return res;
}
