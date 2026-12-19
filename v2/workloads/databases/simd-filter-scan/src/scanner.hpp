#pragma once

#include "chunk.hpp"

namespace simd_scan {

void populate_chunk(ColumnChunk& chunk, uint64_t seed);

// Evaluates compound range + tag + null predicate using SIMD128 bitmasks
// and writes matching row offsets into out_sel.
void filter_chunk_simd(const ColumnChunk& chunk, const RangePredicate& pred, SelectionVector& out_sel);

// Refines an existing selection vector with a secondary float metric predicate
// and accumulates late-materialized projection sums.
void refine_and_project(
    const ColumnChunk& chunk,
    const RangePredicate& pred,
    SelectionVector& sel,
    ScanSummary& summary
);

// Scalar reference filter for verification against SIMD bitmask extraction.
void filter_chunk_scalar(const ColumnChunk& chunk, const RangePredicate& pred, SelectionVector& out_sel);

} // namespace simd_scan
