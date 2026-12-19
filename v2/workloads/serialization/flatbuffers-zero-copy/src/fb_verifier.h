#ifndef GLORP_FB_VERIFIER_H
#define GLORP_FB_VERIFIER_H

#include "fb_types.h"

typedef enum FbVerifyStatus {
    FB_OK = 0,
    FB_ERR_TRUNCATED = 1,
    FB_ERR_BAD_IDENT = 2,
    FB_ERR_ALIGNMENT = 3,
    FB_ERR_OOB_OFFSET = 4,
    FB_ERR_BAD_VTABLE = 5,
    FB_ERR_FIELD_OOB = 6,
    FB_ERR_STRING_NUL = 7,
    FB_ERR_VECTOR_OOB = 8,
    FB_ERR_CYCLE = 9,
    FB_ERR_DEPTH_LIMIT = 10,
    FB_ERR_TABLE_LIMIT = 11,
    FB_ERR_UNION_TYPE = 12
} FbVerifyStatus;

typedef struct FbVisitEntry {
    uint32_t table_pos; /* byte offset + 1 (0 = empty) */
    uint8_t  state;     /* 1 = visiting (active stack), 2 = verified (DAG-safe) */
} FbVisitEntry;

typedef struct FbVerifier {
    const uint8_t *buf;
    size_t         len;
    uint32_t       max_depth;
    uint32_t       max_tables;
    uint32_t       cur_depth;
    uint32_t       tables_verified;
    uint32_t       dag_reuses;
    uint32_t       fields_verified;

    FbVisitEntry  *visited;
    size_t         visited_cap;
    size_t         visited_count;
} FbVerifier;

/* Initializes Wasm reference-types funcref verifier dispatch table */
void fb_verifier_init_dispatch(void);

/* Strictly verifies a complete FlatBuffer root table, file identifier, bounds, alignment, and DAG acyclicity */
FbVerifyStatus fb_verify_buffer(
    const uint8_t *buf,
    size_t len,
    const char expected_ident[4],
    const FbTableSchema *root_schema,
    uint32_t max_depth,
    uint32_t max_tables,
    uint32_t *out_tables_verified,
    uint32_t *out_dag_reuses
);

#endif /* GLORP_FB_VERIFIER_H */
