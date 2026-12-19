#include "ddl_ast.h"
#include "ddl_parser.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <stdint.h>
#include <string.h>

static const char *const kSchemaDdl =
    "-- Relational schema for SQLite DDL & Explain Plan\n"
    "CREATE TABLE IF NOT EXISTS users (\n"
    "    user_id INTEGER PRIMARY KEY AUTOINCREMENT,\n"
    "    email TEXT NOT NULL UNIQUE ON CONFLICT ABORT,\n"
    "    display_name VARCHAR(64) NOT NULL DEFAULT 'anonymous',\n"
    "    reputation NUMERIC CHECK (reputation >= 0),\n"
    "    raw_blob BLOB,\n"
    "    score DOUBLE PRECISION DEFAULT 1.5\n"
    ") STRICT;\n"
    "\n"
    "CREATE TABLE orders (\n"
    "    order_id INTEGER PRIMARY KEY,\n"
    "    user_id INTEGER NOT NULL REFERENCES users(user_id) ON DELETE CASCADE ON UPDATE NO ACTION,\n"
    "    status TEXT NOT NULL CHECK (status IN ('pending', 'paid', 'shipped')),\n"
    "    subtotal_cents INTEGER NOT NULL,\n"
    "    tax_cents INTEGER GENERATED ALWAYS AS (subtotal_cents / 10) STORED,\n"
    "    total_cents INTEGER GENERATED ALWAYS AS (subtotal_cents + tax_cents) VIRTUAL\n"
    ");\n"
    "\n"
    "CREATE TABLE order_items (\n"
    "    order_id INTEGER NOT NULL,\n"
    "    line_no INTEGER NOT NULL,\n"
    "    sku TEXT NOT NULL,\n"
    "    qty INTEGER NOT NULL CHECK (qty > 0),\n"
    "    unit_price REAL NOT NULL,\n"
    "    CONSTRAINT pk_order_items PRIMARY KEY (order_id, line_no) ON CONFLICT REPLACE,\n"
    "    CONSTRAINT fk_item_order FOREIGN KEY (order_id) REFERENCES orders(order_id) ON DELETE CASCADE DEFERRABLE INITIALLY DEFERRED,\n"
    "    CONSTRAINT uq_order_sku UNIQUE (order_id, sku)\n"
    ") WITHOUT ROWID, STRICT;\n"
    "\n"
    "CREATE INDEX idx_orders_user_status ON orders (user_id ASC, status DESC);\n"
    "CREATE UNIQUE INDEX idx_users_email_active ON users (email) WHERE reputation > 0;\n"
    "CREATE INDEX idx_items_sku ON order_items (sku, qty);\n";

static const char *const kQueries[] = {
    "SELECT email, display_name FROM users WHERE user_id = 42",
    "SELECT status FROM orders WHERE user_id = 42 AND status = 'paid'",
    "SELECT * FROM orders WHERE user_id = 7 ORDER BY status DESC",
    "SELECT qty FROM order_items WHERE sku = 'SKU-900' AND qty >= 2",
    "SELECT * FROM order_items WHERE unit_price > 19.99 ORDER BY line_no",
};

static void hash_str(XXH64_state_t *st, SqlStr s) {
    XXH64_update(st, &s.len, sizeof(s.len));
    if (s.len > 0 && s.ptr) XXH64_update(st, s.ptr, s.len);
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    XXH64_state_t st;
    XXH64_reset(&st, 0x53514c495445444cULL);

    SchemaCatalog *cat = (SchemaCatalog *)glorp_malloc(sizeof(SchemaCatalog));
    uint32_t ddl_len = (uint32_t)strlen(kSchemaDdl);
    uint32_t qcount = (uint32_t)(sizeof(kQueries) / sizeof(kQueries[0]));

    for (uint32_t round = 0; round < 32; round++) {
        memset(cat, 0, sizeof(*cat));
        parse_sqlite_ddl(kSchemaDdl, ddl_len, cat);

        XXH64_update(&st, &cat->table_count, sizeof(cat->table_count));
        XXH64_update(&st, &cat->index_count, sizeof(cat->index_count));
        XXH64_update(&st, &cat->parse_errors, sizeof(cat->parse_errors));

        for (uint32_t t = 0; t < cat->table_count; t++) {
            const TableDef *tbl = &cat->tables[t];
            hash_str(&st, tbl->name);
            uint8_t flags = (uint8_t)((tbl->without_rowid ? 1 : 0) | (tbl->strict_mode ? 2 : 0));
            XXH64_update(&st, &flags, 1);
            for (uint32_t c = 0; c < tbl->col_count; c++) {
                const ColumnDef *col = &tbl->cols[c];
                hash_str(&st, col->name);
                uint8_t cmeta[6] = {
                    (uint8_t)col->affinity,
                    (uint8_t)(col->is_pk ? 1 : 0),
                    (uint8_t)(col->not_null ? 1 : 0),
                    (uint8_t)col->gen_kind,
                    (uint8_t)(col->has_fk ? col->fk.on_delete : 0),
                    (uint8_t)(col->is_autoincrement ? 1 : 0),
                };
                XXH64_update(&st, cmeta, sizeof(cmeta));
                hash_str(&st, col->check_expr);
                hash_str(&st, col->gen_expr);
            }
            for (uint32_t k = 0; k < tbl->constraint_count; k++) {
                const TableConstraint *tc = &tbl->constraints[k];
                uint8_t km[3] = {(uint8_t)tc->kind, (uint8_t)tc->conflict, (uint8_t)tc->col_count};
                XXH64_update(&st, km, sizeof(km));
                hash_str(&st, tc->constraint_name);
                for (uint32_t j = 0; j < tc->col_count; j++) hash_str(&st, tc->cols[j]);
                if (tc->kind == TC_FOREIGN_KEY) {
                    hash_str(&st, tc->fk.ref_table);
                    uint8_t act = (uint8_t)tc->fk.on_delete;
                    XXH64_update(&st, &act, 1);
                }
            }
        }

        for (uint32_t q = 0; q < qcount; q++) {
            ExplainPlan plan = explain_select_query(cat, kQueries[q], (uint32_t)strlen(kQueries[q]));
            uint8_t op = (uint8_t)plan.op;
            XXH64_update(&st, &op, 1);
            XXH64_update(&st, &plan.est_cost, sizeof(plan.est_cost));
            XXH64_update(&st, &plan.matched_cols, sizeof(plan.matched_cols));
            hash_str(&st, plan.index_name);
        }
    }

    return XXH64_digest(&st);
}
