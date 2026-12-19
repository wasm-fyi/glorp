#include "mergetree.hpp"

namespace ch_mt {

struct PartCursor {
    const DataPart *part;
    ColumnBatch     batch;
    uint32_t        granule_idx;
    uint32_t        row_in_granule;
    bool            exhausted;

    void init(const DataPart *p, uint32_t &frames_checked) {
        part = p;
        batch = alloc_column_batch(INDEX_GRANULARITY);
        granule_idx = 0;
        row_in_granule = 0;
        exhausted = (p->total_rows == 0);
        if (!exhausted) {
            read_part_granule(part, 0, batch, frames_checked);
        }
    }

    inline PrimaryKey cur_pk() const {
        return PrimaryKey{
            batch.tenant_id[row_in_granule],
            batch.event_ts[row_in_granule],
            batch.user_id[row_in_granule]
        };
    }

    inline EventRow cur_row() const {
        return EventRow{
            batch.tenant_id[row_in_granule],
            batch.event_ts[row_in_granule],
            batch.user_id[row_in_granule],
            batch.revenue_cents[row_in_granule],
            batch.status_code[row_in_granule],
            batch.region_id[row_in_granule]
        };
    }

    void advance(uint32_t &frames_checked) {
        row_in_granule++;
        if (row_in_granule >= batch.count) {
            granule_idx++;
            if (granule_idx >= part->num_granules) {
                exhausted = true;
            } else {
                row_in_granule = 0;
                read_part_granule(part, granule_idx, batch, frames_checked);
            }
        }
    }

    void destroy() {
        free_column_batch(batch);
    }
};

DataPart *merge_parts_kway(
    const DataPart *const *parts,
    uint32_t num_parts,
    uint32_t new_part_id,
    PartFormat out_fmt,
    bool replacing_dedup) {

    uint32_t max_rows = 0;
    for (uint32_t i = 0; i < num_parts; i++) {
        max_rows += parts[i]->total_rows;
    }

    EventRow *merged = (EventRow *)glorp_malloc((size_t)max_rows * sizeof(EventRow));
    PartCursor *cursors = (PartCursor *)glorp_malloc((size_t)num_parts * sizeof(PartCursor));
    uint32_t frames_checked = 0;

    for (uint32_t i = 0; i < num_parts; i++) {
        cursors[i].init(parts[i], frames_checked);
    }

    uint32_t out_n = 0;
    while (true) {
        int32_t best = -1;
        PrimaryKey best_pk{0, 0, 0};
        for (uint32_t i = 0; i < num_parts; i++) {
            if (cursors[i].exhausted) continue;
            PrimaryKey pk = cursors[i].cur_pk();
            // Tie-break by higher part index (newer part wins in ReplacingMergeTree!)
            if (best < 0) {
                best = (int32_t)i;
                best_pk = pk;
            } else {
                int c = cmp_pk(pk, best_pk);
                if (c < 0 || (c == 0 && (int32_t)i > best)) {
                    best = (int32_t)i;
                    best_pk = pk;
                }
            }
        }
        if (best < 0) break;

        EventRow row = cursors[best].cur_row();
        if (replacing_dedup && out_n > 0) {
            PrimaryKey prev{merged[out_n - 1u].tenant_id, merged[out_n - 1u].event_ts, merged[out_n - 1u].user_id};
            if (cmp_pk(prev, best_pk) == 0) {
                // Keep newest version (overwrite if from newer part)
                merged[out_n - 1u] = row;
            } else {
                merged[out_n++] = row;
            }
        } else {
            merged[out_n++] = row;
        }
        cursors[best].advance(frames_checked);
    }

    for (uint32_t i = 0; i < num_parts; i++) {
        cursors[i].destroy();
    }
    glorp_free(cursors);

    DataPart *out_part = write_mergetree_part(new_part_id, out_fmt, merged, out_n);
    glorp_free(merged);
    return out_part;
}

} // namespace ch_mt
