#include <stdint.h>
#include <stddef.h>
#include <string.h>
#include "glorp_shim.h"
#include "yyjson.h"

/* Action kinds matching D enum DeltaActionKind */
enum {
    ACT_PROTOCOL = 1,
    ACT_METADATA = 2,
    ACT_ADD      = 3,
    ACT_REMOVE   = 4,
    ACT_TXN      = 5
};

typedef struct {
    uint32_t kind;
    uint32_t min_reader;
    uint32_t min_writer;
    uint64_t size_bytes;
    int64_t  mod_time;
    uint32_t data_change;
    int64_t  num_records;
    int64_t  min_ts;
    int64_t  max_ts;
    int64_t  min_amount;
    int64_t  max_amount;
    int64_t  null_count;
    int64_t  txn_version;
    uint32_t schema_version;
    char     path[64];
    char     region[16];
    char     dt[16];
    char     app_id[24];
} DeltaActionRaw;

static void copy_cstr(char *dst, size_t cap, const char *src) {
    if (!src) { dst[0] = '\0'; return; }
    size_t n = strlen(src);
    if (n >= cap) n = cap - 1;
    memcpy(dst, src, n);
    dst[n] = '\0';
}

/* Serialize one DeltaActionRaw as a single JSON line via yyjson_mut_doc (returns bytes written). */
size_t delta_serialize_action_json(const DeltaActionRaw *act, char *out_buf, size_t out_cap) {
    yyjson_mut_doc *doc = yyjson_mut_doc_new(NULL);
    yyjson_mut_val *root = yyjson_mut_obj(doc);
    yyjson_mut_doc_set_root(doc, root);

    if (act->kind == ACT_PROTOCOL) {
        yyjson_mut_val *p = yyjson_mut_obj(doc);
        yyjson_mut_obj_add_uint(doc, p, "minReaderVersion", act->min_reader);
        yyjson_mut_obj_add_uint(doc, p, "minWriterVersion", act->min_writer);
        yyjson_mut_obj_add_val(doc, root, "protocol", p);
    } else if (act->kind == ACT_METADATA) {
        yyjson_mut_val *m = yyjson_mut_obj(doc);
        yyjson_mut_obj_add_str(doc, m, "id", "delta-tbl-01");
        yyjson_mut_obj_add_uint(doc, m, "schemaVer", act->schema_version);
        yyjson_mut_val *parts = yyjson_mut_arr(doc);
        yyjson_mut_arr_add_str(doc, parts, "region");
        yyjson_mut_arr_add_str(doc, parts, "dt");
        yyjson_mut_obj_add_val(doc, m, "partitionColumns", parts);
        yyjson_mut_obj_add_val(doc, root, "metaData", m);
    } else if (act->kind == ACT_ADD) {
        /* Build nested JSON stats string first, just like real Delta Lake! */
        yyjson_mut_doc *sdoc = yyjson_mut_doc_new(NULL);
        yyjson_mut_val *sroot = yyjson_mut_obj(sdoc);
        yyjson_mut_doc_set_root(sdoc, sroot);
        yyjson_mut_obj_add_sint(sdoc, sroot, "numRecords", act->num_records);
        yyjson_mut_val *mn = yyjson_mut_obj(sdoc);
        yyjson_mut_obj_add_sint(sdoc, mn, "event_ts", act->min_ts);
        yyjson_mut_obj_add_sint(sdoc, mn, "amount_cents", act->min_amount);
        yyjson_mut_obj_add_val(sdoc, sroot, "minValues", mn);
        yyjson_mut_val *mx = yyjson_mut_obj(sdoc);
        yyjson_mut_obj_add_sint(sdoc, mx, "event_ts", act->max_ts);
        yyjson_mut_obj_add_sint(sdoc, mx, "amount_cents", act->max_amount);
        yyjson_mut_obj_add_val(sdoc, sroot, "maxValues", mx);
        yyjson_mut_val *nc = yyjson_mut_obj(sdoc);
        yyjson_mut_obj_add_sint(sdoc, nc, "amount_cents", act->null_count);
        yyjson_mut_obj_add_val(sdoc, sroot, "nullCount", nc);
        size_t slen = 0;
        char *sjson = yyjson_mut_write(sdoc, 0, &slen);
        yyjson_mut_doc_free(sdoc);

        yyjson_mut_val *a = yyjson_mut_obj(doc);
        yyjson_mut_obj_add_str(doc, a, "path", act->path);
        yyjson_mut_val *pv = yyjson_mut_obj(doc);
        yyjson_mut_obj_add_str(doc, pv, "region", act->region);
        yyjson_mut_obj_add_str(doc, pv, "dt", act->dt);
        yyjson_mut_obj_add_val(doc, a, "partitionValues", pv);
        yyjson_mut_obj_add_uint(doc, a, "size", act->size_bytes);
        yyjson_mut_obj_add_sint(doc, a, "modificationTime", act->mod_time);
        yyjson_mut_obj_add_bool(doc, a, "dataChange", act->data_change != 0);
        if (sjson) {
            yyjson_mut_obj_add_strcpy(doc, a, "stats", sjson);
            glorp_free(sjson);
        }
        yyjson_mut_obj_add_val(doc, root, "add", a);
    } else if (act->kind == ACT_REMOVE) {
        yyjson_mut_val *r = yyjson_mut_obj(doc);
        yyjson_mut_obj_add_str(doc, r, "path", act->path);
        yyjson_mut_obj_add_sint(doc, r, "deletionTimestamp", act->mod_time);
        yyjson_mut_obj_add_bool(doc, r, "dataChange", act->data_change != 0);
        yyjson_mut_obj_add_val(doc, root, "remove", r);
    } else if (act->kind == ACT_TXN) {
        yyjson_mut_val *t = yyjson_mut_obj(doc);
        yyjson_mut_obj_add_str(doc, t, "appId", act->app_id);
        yyjson_mut_obj_add_sint(doc, t, "version", act->txn_version);
        yyjson_mut_obj_add_val(doc, root, "txn", t);
    }

    size_t jlen = 0;
    char *jstr = yyjson_mut_write(doc, 0, &jlen);
    yyjson_mut_doc_free(doc);
    if (!jstr) return 0;

    size_t copy_n = jlen;
    if (copy_n + 1 >= out_cap) copy_n = out_cap - 2;
    memcpy(out_buf, jstr, copy_n);
    out_buf[copy_n] = '\n';
    out_buf[copy_n + 1] = '\0';
    glorp_free(jstr);
    return copy_n + 1;
}

/* Parse a single NDJSON Delta action line (including nested stats JSON string!) via yyjson. */
int32_t delta_parse_action_json(const char *line, size_t len, DeltaActionRaw *out) {
    memset(out, 0, sizeof(*out));
    yyjson_doc *doc = yyjson_read(line, len, 0);
    if (!doc) return -1;
    yyjson_val *root = yyjson_doc_get_root(doc);
    if (!yyjson_is_obj(root)) {
        yyjson_doc_free(doc);
        return -2;
    }

    yyjson_val *v = NULL;
    if ((v = yyjson_obj_get(root, "protocol")) != NULL) {
        out->kind = ACT_PROTOCOL;
        out->min_reader = (uint32_t)yyjson_get_uint(yyjson_obj_get(v, "minReaderVersion"));
        out->min_writer = (uint32_t)yyjson_get_uint(yyjson_obj_get(v, "minWriterVersion"));
    } else if ((v = yyjson_obj_get(root, "metaData")) != NULL) {
        out->kind = ACT_METADATA;
        out->schema_version = (uint32_t)yyjson_get_uint(yyjson_obj_get(v, "schemaVer"));
    } else if ((v = yyjson_obj_get(root, "add")) != NULL) {
        out->kind = ACT_ADD;
        copy_cstr(out->path, sizeof(out->path), yyjson_get_str(yyjson_obj_get(v, "path")));
        yyjson_val *pv = yyjson_obj_get(v, "partitionValues");
        if (pv) {
            copy_cstr(out->region, sizeof(out->region), yyjson_get_str(yyjson_obj_get(pv, "region")));
            copy_cstr(out->dt, sizeof(out->dt), yyjson_get_str(yyjson_obj_get(pv, "dt")));
        }
        out->size_bytes = yyjson_get_uint(yyjson_obj_get(v, "size"));
        out->mod_time = yyjson_get_sint(yyjson_obj_get(v, "modificationTime"));
        out->data_change = yyjson_get_bool(yyjson_obj_get(v, "dataChange")) ? 1u : 0u;

        yyjson_val *st_val = yyjson_obj_get(v, "stats");
        if (yyjson_is_str(st_val)) {
            const char *sstr = yyjson_get_str(st_val);
            size_t slen = yyjson_get_len(st_val);
            yyjson_doc *sdoc = yyjson_read(sstr, slen, 0);
            if (sdoc) {
                yyjson_val *sr = yyjson_doc_get_root(sdoc);
                out->num_records = yyjson_get_sint(yyjson_obj_get(sr, "numRecords"));
                yyjson_val *mn = yyjson_obj_get(sr, "minValues");
                if (mn) {
                    out->min_ts = yyjson_get_sint(yyjson_obj_get(mn, "event_ts"));
                    out->min_amount = yyjson_get_sint(yyjson_obj_get(mn, "amount_cents"));
                }
                yyjson_val *mx = yyjson_obj_get(sr, "maxValues");
                if (mx) {
                    out->max_ts = yyjson_get_sint(yyjson_obj_get(mx, "event_ts"));
                    out->max_amount = yyjson_get_sint(yyjson_obj_get(mx, "amount_cents"));
                }
                yyjson_val *nc = yyjson_obj_get(sr, "nullCount");
                if (nc) {
                    out->null_count = yyjson_get_sint(yyjson_obj_get(nc, "amount_cents"));
                }
                yyjson_doc_free(sdoc);
            }
        }
    } else if ((v = yyjson_obj_get(root, "remove")) != NULL) {
        out->kind = ACT_REMOVE;
        copy_cstr(out->path, sizeof(out->path), yyjson_get_str(yyjson_obj_get(v, "path")));
        out->mod_time = yyjson_get_sint(yyjson_obj_get(v, "deletionTimestamp"));
        out->data_change = yyjson_get_bool(yyjson_obj_get(v, "dataChange")) ? 1u : 0u;
    } else if ((v = yyjson_obj_get(root, "txn")) != NULL) {
        out->kind = ACT_TXN;
        copy_cstr(out->app_id, sizeof(out->app_id), yyjson_get_str(yyjson_obj_get(v, "appId")));
        out->txn_version = yyjson_get_sint(yyjson_obj_get(v, "version"));
    } else {
        yyjson_doc_free(doc);
        return -3;
    }

    yyjson_doc_free(doc);
    return 0;
}
