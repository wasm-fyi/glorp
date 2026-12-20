#pragma once
#include <stdint.h>
#include <stddef.h>

static constexpr uint32_t MAX_TABLES = 16;
static constexpr uint32_t MAX_COLS_PER_TABLE = 8;
static constexpr uint32_t MAX_INDEXES_PER_TABLE = 4;
static constexpr uint32_t HIST_BUCKETS = 16;

struct Histogram {
    int32_t bounds[HIST_BUCKETS + 1];
    double ndv;
    double null_frac;
    bool valid;

    double estimate_eq(int32_t val) const;
    double estimate_range(int32_t lo, int32_t hi) const;
};

struct ColumnMeta {
    char name[24];
    Histogram hist;
};

struct IndexMeta {
    uint8_t col_idx;
    bool clustered;
    uint8_t tree_height;
};

struct TableMeta {
    char name[24];
    double row_count;
    double page_count;
    uint32_t avg_row_bytes;
    uint8_t num_cols;
    uint8_t num_indexes;
    ColumnMeta cols[MAX_COLS_PER_TABLE];
    IndexMeta indexes[MAX_INDEXES_PER_TABLE];
};

struct Catalog {
    TableMeta tables[MAX_TABLES];
    uint32_t num_tables;

    int find_table(const char* name) const;
    int find_col(uint32_t tbl_id, const char* col_name) const;
    bool load_from_json(const char* json, size_t len);
};
