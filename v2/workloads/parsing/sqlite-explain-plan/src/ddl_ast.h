#pragma once

#include <stdbool.h>
#include <stdint.h>

typedef struct {
    const char *ptr;
    uint32_t len;
} SqlStr;

typedef enum {
    AFF_INTEGER = 0,
    AFF_TEXT = 1,
    AFF_BLOB = 2,
    AFF_REAL = 3,
    AFF_NUMERIC = 4,
} SqlAffinity;

typedef enum {
    FK_NO_ACTION = 0,
    FK_RESTRICT,
    FK_SET_NULL,
    FK_SET_DEFAULT,
    FK_CASCADE,
} FkAction;

typedef enum {
    CONFLICT_NONE = 0,
    CONFLICT_ROLLBACK,
    CONFLICT_ABORT,
    CONFLICT_FAIL,
    CONFLICT_IGNORE,
    CONFLICT_REPLACE,
} ConflictClause;

typedef enum {
    GEN_NONE = 0,
    GEN_VIRTUAL,
    GEN_STORED,
} GeneratedKind;

typedef struct {
    SqlStr ref_table;
    SqlStr ref_cols[8];
    uint32_t ref_col_count;
    FkAction on_delete;
    FkAction on_update;
    bool deferrable;
} ForeignKeySpec;

typedef struct {
    SqlStr name;
    SqlStr decl_type;
    SqlAffinity affinity;
    bool is_pk;
    bool is_autoincrement;
    bool not_null;
    bool is_unique;
    ConflictClause pk_conflict;
    GeneratedKind gen_kind;
    SqlStr default_expr;
    SqlStr check_expr;
    SqlStr gen_expr;
    bool has_fk;
    ForeignKeySpec fk;
} ColumnDef;

typedef enum {
    TC_PRIMARY_KEY = 0,
    TC_UNIQUE,
    TC_CHECK,
    TC_FOREIGN_KEY,
} TableConstraintKind;

typedef struct {
    TableConstraintKind kind;
    SqlStr constraint_name;
    SqlStr cols[8];
    uint32_t col_count;
    ConflictClause conflict;
    SqlStr check_expr;
    ForeignKeySpec fk;
} TableConstraint;

typedef struct {
    SqlStr name;
    bool if_not_exists;
    bool without_rowid;
    bool strict_mode;
    ColumnDef cols[32];
    uint32_t col_count;
    TableConstraint constraints[16];
    uint32_t constraint_count;
} TableDef;

typedef struct {
    SqlStr name;
    SqlStr table_name;
    bool is_unique;
    bool is_partial;
    SqlStr cols[8];
    bool desc[8];
    uint32_t col_count;
} IndexDef;

typedef enum {
    PLAN_SCAN = 0,
    PLAN_SEARCH_ROWID,
    PLAN_SEARCH_PK,
    PLAN_SEARCH_INDEX,
    PLAN_COVERING_INDEX,
} PlanOpKind;

typedef struct {
    PlanOpKind op;
    SqlStr table_name;
    SqlStr index_name;
    uint32_t est_cost;
    uint32_t matched_cols;
    bool uses_temp_btree;
} ExplainPlan;

typedef struct {
    TableDef tables[16];
    uint32_t table_count;
    IndexDef indexes[24];
    uint32_t index_count;
    uint32_t parse_errors;
} SchemaCatalog;
