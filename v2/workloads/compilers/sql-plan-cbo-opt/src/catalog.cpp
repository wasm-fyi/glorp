#include "catalog.hpp"
#include "yyjson.h"
#include <string.h>

static double clamp01(double v) {
    if (v < 0.0001) return 0.0001;
    if (v > 1.0) return 1.0;
    return v;
}

double Histogram::estimate_eq(int32_t val) const {
    if (!valid || ndv <= 0.0) return 0.1;
    if (val < bounds[0] || val > bounds[HIST_BUCKETS]) {
        return 0.0001;
    }
    return clamp01((1.0 - null_frac) / ndv);
}

double Histogram::estimate_range(int32_t lo, int32_t hi) const {
    if (!valid) return 0.25;
    if (hi < lo) return 0.0001;
    if (hi < bounds[0] || lo > bounds[HIST_BUCKETS]) return 0.0001;

    double total = 0.0;
    const double bucket_mass = (1.0 - null_frac) / static_cast<double>(HIST_BUCKETS);

    for (uint32_t i = 0; i < HIST_BUCKETS; i++) {
        int32_t b_lo = bounds[i];
        int32_t b_hi = bounds[i + 1];
        if (b_hi <= b_lo) b_hi = b_lo + 1;
        if (hi < b_lo || lo > b_hi) continue;

        int32_t o_lo = lo > b_lo ? lo : b_lo;
        int32_t o_hi = hi < b_hi ? hi : b_hi;
        double span = static_cast<double>(b_hi - b_lo);
        double overlap = static_cast<double>(o_hi - o_lo);
        if (overlap <= 0.0) overlap = 0.5;
        double frac = overlap / span;
        if (frac > 1.0) frac = 1.0;
        total += bucket_mass * frac;
    }
    return clamp01(total);
}

int Catalog::find_table(const char* name) const {
    for (uint32_t i = 0; i < num_tables; i++) {
        if (strcmp(tables[i].name, name) == 0) return static_cast<int>(i);
    }
    return -1;
}

int Catalog::find_col(uint32_t tbl_id, const char* col_name) const {
    if (tbl_id >= num_tables) return -1;
    const TableMeta& t = tables[tbl_id];
    for (uint8_t c = 0; c < t.num_cols; c++) {
        if (strcmp(t.cols[c].name, col_name) == 0) return static_cast<int>(c);
    }
    return -1;
}

static void copy_name(char* dst, size_t cap, const char* src) {
    if (!src) {
        dst[0] = '\0';
        return;
    }
    size_t i = 0;
    while (i + 1 < cap && src[i] != '\0') {
        dst[i] = src[i];
        i++;
    }
    dst[i] = '\0';
}

bool Catalog::load_from_json(const char* json, size_t len) {
    num_tables = 0;
    yyjson_doc* doc = yyjson_read(json, len, 0);
    if (!doc) return false;
    yyjson_val* root = yyjson_doc_get_root(doc);
    yyjson_val* jtables = yyjson_obj_get(root, "tables");
    if (!jtables || !yyjson_is_arr(jtables)) {
        yyjson_doc_free(doc);
        return false;
    }

    size_t idx, max;
    yyjson_val* jtbl;
    yyjson_arr_foreach(jtables, idx, max, jtbl) {
        if (num_tables >= MAX_TABLES) break;
        TableMeta& tm = tables[num_tables++];
        memset(&tm, 0, sizeof(TableMeta));
        copy_name(tm.name, sizeof(tm.name), yyjson_get_str(yyjson_obj_get(jtbl, "name")));
        tm.row_count = yyjson_get_num(yyjson_obj_get(jtbl, "rows"));
        tm.page_count = yyjson_get_num(yyjson_obj_get(jtbl, "pages"));
        tm.avg_row_bytes = static_cast<uint32_t>(yyjson_get_uint(yyjson_obj_get(jtbl, "row_bytes")));

        yyjson_val* jcols = yyjson_obj_get(jtbl, "cols");
        size_t cidx, cmax;
        yyjson_val* jcol;
        yyjson_arr_foreach(jcols, cidx, cmax, jcol) {
            if (tm.num_cols >= MAX_COLS_PER_TABLE) break;
            ColumnMeta& cm = tm.cols[tm.num_cols++];
            copy_name(cm.name, sizeof(cm.name), yyjson_get_str(yyjson_obj_get(jcol, "name")));
            cm.hist.ndv = yyjson_get_num(yyjson_obj_get(jcol, "ndv"));
            cm.hist.null_frac = yyjson_get_num(yyjson_obj_get(jcol, "null_frac"));
            int32_t lo = static_cast<int32_t>(yyjson_get_sint(yyjson_obj_get(jcol, "min")));
            int32_t hi = static_cast<int32_t>(yyjson_get_sint(yyjson_obj_get(jcol, "max")));
            int32_t skew = static_cast<int32_t>(yyjson_get_sint(yyjson_obj_get(jcol, "skew")));
            cm.hist.valid = true;
            // Construct 16 equi-depth bucket boundaries with optional right/left skew
            double span = static_cast<double>(hi - lo);
            for (uint32_t b = 0; b <= HIST_BUCKETS; b++) {
                double t = static_cast<double>(b) / static_cast<double>(HIST_BUCKETS);
                if (skew > 0) {
                    t = t * (0.4 + 0.6 * t);
                } else if (skew < 0) {
                    t = 1.0 - (1.0 - t) * (0.4 + 0.6 * (1.0 - t));
                }
                cm.hist.bounds[b] = lo + static_cast<int32_t>(span * t);
            }
            cm.hist.bounds[HIST_BUCKETS] = hi;
        }

        yyjson_val* jidxs = yyjson_obj_get(jtbl, "indexes");
        if (jidxs && yyjson_is_arr(jidxs)) {
            size_t iidx, imax;
            yyjson_val* jidx;
            yyjson_arr_foreach(jidxs, iidx, imax, jidx) {
                if (tm.num_indexes >= MAX_INDEXES_PER_TABLE) break;
                const char* cname = yyjson_get_str(yyjson_obj_get(jidx, "col"));
                int cpos = -1;
                for (uint8_t c = 0; c < tm.num_cols; c++) {
                    if (strcmp(tm.cols[c].name, cname) == 0) {
                        cpos = c;
                        break;
                    }
                }
                if (cpos >= 0) {
                    IndexMeta& im = tm.indexes[tm.num_indexes++];
                    im.col_idx = static_cast<uint8_t>(cpos);
                    im.clustered = yyjson_get_bool(yyjson_obj_get(jidx, "clustered"));
                    im.tree_height = static_cast<uint8_t>(yyjson_get_uint(yyjson_obj_get(jidx, "height")));
                }
            }
        }
    }

    yyjson_doc_free(doc);
    return num_tables > 0;
}
