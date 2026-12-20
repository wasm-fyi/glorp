#include "ddl_parser.h"
#include "lexer.h"
#include <string.h>

typedef struct {
    SqlLexer lex;
    SqlToken cur;
    SchemaCatalog *cat;
} DdlParser;

static void advance(DdlParser *p) {
    p->cur = sql_lexer_next(&p->lex);
}

static bool at_kw(const DdlParser *p, const char *kw) {
    return p->cur.kind == STK_IDENT && sql_str_eq_ci(p->cur.text, kw);
}

static bool match_kw(DdlParser *p, const char *kw) {
    if (at_kw(p, kw)) {
        advance(p);
        return true;
    }
    return false;
}

static bool match_tok(DdlParser *p, SqlTokKind k) {
    if (p->cur.kind == k) {
        advance(p);
        return true;
    }
    return false;
}

static void expect_tok(DdlParser *p, SqlTokKind k) {
    if (!match_tok(p, k)) {
        p->cat->parse_errors++;
    }
}

SqlAffinity compute_sqlite_affinity(SqlStr decl_type) {
    if (decl_type.len == 0) return AFF_BLOB;
    if (sql_str_contains_ci(decl_type, "INT")) return AFF_INTEGER;
    if (sql_str_contains_ci(decl_type, "CHAR") ||
        sql_str_contains_ci(decl_type, "CLOB") ||
        sql_str_contains_ci(decl_type, "TEXT")) return AFF_TEXT;
    if (sql_str_contains_ci(decl_type, "BLOB")) return AFF_BLOB;
    if (sql_str_contains_ci(decl_type, "REAL") ||
        sql_str_contains_ci(decl_type, "FLOA") ||
        sql_str_contains_ci(decl_type, "DOUB")) return AFF_REAL;
    return AFF_NUMERIC;
}

static SqlStr capture_balanced_parens(DdlParser *p) {
    const char *start = p->cur.text.ptr;
    expect_tok(p, STK_LPAREN);
    uint32_t depth = 1;
    const char *end = start;
    while (depth > 0 && p->cur.kind != STK_EOF) {
        end = p->cur.text.ptr + p->cur.text.len;
        if (p->cur.kind == STK_LPAREN) depth++;
        else if (p->cur.kind == STK_RPAREN) depth--;
        advance(p);
    }
    return (SqlStr){start, (uint32_t)(end >= start ? end - start : 0)};
}

static ConflictClause parse_conflict_clause(DdlParser *p) {
    if (!match_kw(p, "ON")) return CONFLICT_NONE;
    if (!match_kw(p, "CONFLICT")) return CONFLICT_NONE;
    if (match_kw(p, "ROLLBACK")) return CONFLICT_ROLLBACK;
    if (match_kw(p, "ABORT")) return CONFLICT_ABORT;
    if (match_kw(p, "FAIL")) return CONFLICT_FAIL;
    if (match_kw(p, "IGNORE")) return CONFLICT_IGNORE;
    if (match_kw(p, "REPLACE")) return CONFLICT_REPLACE;
    return CONFLICT_NONE;
}

static FkAction parse_fk_action(DdlParser *p) {
    if (match_kw(p, "CASCADE")) return FK_CASCADE;
    if (match_kw(p, "RESTRICT")) return FK_RESTRICT;
    if (match_kw(p, "NO")) { match_kw(p, "ACTION"); return FK_NO_ACTION; }
    if (match_kw(p, "SET")) {
        if (match_kw(p, "NULL")) return FK_SET_NULL;
        if (match_kw(p, "DEFAULT")) return FK_SET_DEFAULT;
    }
    return FK_NO_ACTION;
}

static ForeignKeySpec parse_fk_clause(DdlParser *p) {
    ForeignKeySpec fk;
    memset(&fk, 0, sizeof(fk));
    if (p->cur.kind == STK_IDENT) {
        fk.ref_table = p->cur.text;
        advance(p);
    }
    if (match_tok(p, STK_LPAREN)) {
        while (p->cur.kind != STK_RPAREN && p->cur.kind != STK_EOF) {
            if (p->cur.kind == STK_IDENT && fk.ref_col_count < 8) {
                fk.ref_cols[fk.ref_col_count++] = p->cur.text;
            }
            advance(p);
            if (!match_tok(p, STK_COMMA)) break;
        }
        expect_tok(p, STK_RPAREN);
    }
    while (at_kw(p, "ON") || at_kw(p, "MATCH") || at_kw(p, "DEFERRABLE") || at_kw(p, "NOT")) {
        if (match_kw(p, "ON")) {
            if (match_kw(p, "DELETE")) fk.on_delete = parse_fk_action(p);
            else if (match_kw(p, "UPDATE")) fk.on_update = parse_fk_action(p);
        } else if (match_kw(p, "MATCH")) {
            if (p->cur.kind == STK_IDENT) advance(p);
        } else if (match_kw(p, "NOT")) {
            match_kw(p, "DEFERRABLE");
            fk.deferrable = false;
        } else if (match_kw(p, "DEFERRABLE")) {
            fk.deferrable = true;
            if (match_kw(p, "INITIALLY")) {
                if (!match_kw(p, "DEFERRED")) match_kw(p, "IMMEDIATE");
            }
        }
    }
    return fk;
}

static bool is_column_constraint_kw(const DdlParser *p) {
    return at_kw(p, "CONSTRAINT") || at_kw(p, "PRIMARY") || at_kw(p, "NOT") ||
           at_kw(p, "UNIQUE") || at_kw(p, "CHECK") || at_kw(p, "DEFAULT") ||
           at_kw(p, "COLLATE") || at_kw(p, "REFERENCES") || at_kw(p, "GENERATED") ||
           at_kw(p, "AS");
}

static void parse_indexed_col_list(DdlParser *p, SqlStr out_cols[8], bool out_desc[8], uint32_t *out_cnt) {
    expect_tok(p, STK_LPAREN);
    *out_cnt = 0;
    while (p->cur.kind != STK_RPAREN && p->cur.kind != STK_EOF) {
        if (p->cur.kind == STK_IDENT && *out_cnt < 8) {
            uint32_t idx = (*out_cnt)++;
            out_cols[idx] = p->cur.text;
            out_desc[idx] = false;
            advance(p);
            if (match_kw(p, "COLLATE") && p->cur.kind == STK_IDENT) advance(p);
            if (match_kw(p, "DESC")) out_desc[idx] = true;
            else match_kw(p, "ASC");
        } else {
            advance(p);
        }
        if (!match_tok(p, STK_COMMA)) break;
    }
    expect_tok(p, STK_RPAREN);
}

static void parse_table_constraint(DdlParser *p, TableDef *tbl) {
    TableConstraint tc;
    memset(&tc, 0, sizeof(tc));
    if (match_kw(p, "CONSTRAINT") && p->cur.kind == STK_IDENT) {
        tc.constraint_name = p->cur.text;
        advance(p);
    }
    if (match_kw(p, "PRIMARY")) {
        match_kw(p, "KEY");
        tc.kind = TC_PRIMARY_KEY;
        bool dummy_desc[8];
        parse_indexed_col_list(p, tc.cols, dummy_desc, &tc.col_count);
        tc.conflict = parse_conflict_clause(p);
    } else if (match_kw(p, "UNIQUE")) {
        tc.kind = TC_UNIQUE;
        bool dummy_desc[8];
        parse_indexed_col_list(p, tc.cols, dummy_desc, &tc.col_count);
        tc.conflict = parse_conflict_clause(p);
    } else if (match_kw(p, "CHECK")) {
        tc.kind = TC_CHECK;
        tc.check_expr = capture_balanced_parens(p);
    } else if (match_kw(p, "FOREIGN")) {
        match_kw(p, "KEY");
        tc.kind = TC_FOREIGN_KEY;
        bool dummy_desc[8];
        parse_indexed_col_list(p, tc.cols, dummy_desc, &tc.col_count);
        if (match_kw(p, "REFERENCES")) {
            tc.fk = parse_fk_clause(p);
        }
    } else {
        p->cat->parse_errors++;
        while (p->cur.kind != STK_COMMA && p->cur.kind != STK_RPAREN && p->cur.kind != STK_EOF) {
            advance(p);
        }
    }
    if (tbl->constraint_count < 16) {
        tbl->constraints[tbl->constraint_count++] = tc;
    }
}

static void parse_column_def(DdlParser *p, TableDef *tbl) {
    ColumnDef col;
    memset(&col, 0, sizeof(col));
    col.name = p->cur.text;
    advance(p);

    // Optional type name (possibly multi-word like DOUBLE PRECISION or VARCHAR(64))
    if (p->cur.kind == STK_IDENT && !is_column_constraint_kw(p)) {
        const char *tstart = p->cur.text.ptr;
        const char *tend = tstart + p->cur.text.len;
        advance(p);
        while (p->cur.kind == STK_IDENT && !is_column_constraint_kw(p)) {
            tend = p->cur.text.ptr + p->cur.text.len;
            advance(p);
        }
        if (p->cur.kind == STK_LPAREN) {
            SqlStr args = capture_balanced_parens(p);
            if (args.len > 0) tend = args.ptr + args.len;
        }
        col.decl_type = (SqlStr){tstart, (uint32_t)(tend - tstart)};
    }
    col.affinity = compute_sqlite_affinity(col.decl_type);

    while (p->cur.kind != STK_COMMA && p->cur.kind != STK_RPAREN && p->cur.kind != STK_EOF) {
        if (match_kw(p, "CONSTRAINT") && p->cur.kind == STK_IDENT) {
            advance(p);
            continue;
        }
        if (match_kw(p, "PRIMARY")) {
            match_kw(p, "KEY");
            col.is_pk = true;
            if (!match_kw(p, "ASC")) match_kw(p, "DESC");
            col.pk_conflict = parse_conflict_clause(p);
            if (match_kw(p, "AUTOINCREMENT")) col.is_autoincrement = true;
        } else if (match_kw(p, "NOT")) {
            if (match_kw(p, "NULL")) {
                col.not_null = true;
                (void)parse_conflict_clause(p);
            }
        } else if (match_kw(p, "UNIQUE")) {
            col.is_unique = true;
            (void)parse_conflict_clause(p);
        } else if (match_kw(p, "CHECK")) {
            col.check_expr = capture_balanced_parens(p);
        } else if (match_kw(p, "DEFAULT")) {
            if (p->cur.kind == STK_LPAREN) {
                col.default_expr = capture_balanced_parens(p);
            } else {
                const char *dstart = p->cur.text.ptr;
                if (p->cur.kind == STK_PLUS || p->cur.kind == STK_MINUS) advance(p);
                col.default_expr = (SqlStr){dstart, (uint32_t)((p->cur.text.ptr + p->cur.text.len) - dstart)};
                advance(p);
            }
        } else if (match_kw(p, "COLLATE")) {
            if (p->cur.kind == STK_IDENT) advance(p);
        } else if (match_kw(p, "REFERENCES")) {
            col.has_fk = true;
            col.fk = parse_fk_clause(p);
        } else if (match_kw(p, "GENERATED") || at_kw(p, "AS")) {
            match_kw(p, "ALWAYS");
            if (match_kw(p, "AS")) {
                col.gen_expr = capture_balanced_parens(p);
                if (match_kw(p, "STORED")) col.gen_kind = GEN_STORED;
                else { match_kw(p, "VIRTUAL"); col.gen_kind = GEN_VIRTUAL; }
            }
        } else {
            advance(p);
        }
    }

    if (tbl->col_count < 32) {
        tbl->cols[tbl->col_count++] = col;
    }
}

static void parse_create_stmt(DdlParser *p) {
    match_kw(p, "TEMP");
    match_kw(p, "TEMPORARY");
    bool is_unique_idx = match_kw(p, "UNIQUE");

    if (match_kw(p, "TABLE")) {
        if (p->cat->table_count >= 16) {
            while (p->cur.kind != STK_SEMI && p->cur.kind != STK_EOF) advance(p);
            match_tok(p, STK_SEMI);
            return;
        }
        TableDef *tbl = &p->cat->tables[p->cat->table_count++];
        memset(tbl, 0, sizeof(*tbl));
        if (match_kw(p, "IF")) {
            match_kw(p, "NOT");
            match_kw(p, "EXISTS");
            tbl->if_not_exists = true;
        }
        if (p->cur.kind == STK_IDENT) {
            tbl->name = p->cur.text;
            advance(p);
            if (match_tok(p, STK_DOT) && p->cur.kind == STK_IDENT) {
                tbl->name = p->cur.text;
                advance(p);
            }
        }
        expect_tok(p, STK_LPAREN);
        while (p->cur.kind != STK_RPAREN && p->cur.kind != STK_EOF) {
            if (at_kw(p, "CONSTRAINT") || at_kw(p, "PRIMARY") || at_kw(p, "UNIQUE") ||
                at_kw(p, "CHECK") || at_kw(p, "FOREIGN")) {
                parse_table_constraint(p, tbl);
            } else if (p->cur.kind == STK_IDENT) {
                parse_column_def(p, tbl);
            } else {
                p->cat->parse_errors++;
                advance(p);
            }
            if (!match_tok(p, STK_COMMA)) break;
        }
        expect_tok(p, STK_RPAREN);
        while (p->cur.kind != STK_SEMI && p->cur.kind != STK_EOF) {
            if (match_kw(p, "WITHOUT")) {
                match_kw(p, "ROWID");
                tbl->without_rowid = true;
            } else if (match_kw(p, "STRICT")) {
                tbl->strict_mode = true;
            } else {
                advance(p);
            }
            match_tok(p, STK_COMMA);
        }
        match_tok(p, STK_SEMI);
    } else if (match_kw(p, "INDEX")) {
        if (p->cat->index_count >= 24) {
            while (p->cur.kind != STK_SEMI && p->cur.kind != STK_EOF) advance(p);
            match_tok(p, STK_SEMI);
            return;
        }
        IndexDef *idx = &p->cat->indexes[p->cat->index_count++];
        memset(idx, 0, sizeof(*idx));
        idx->is_unique = is_unique_idx;
        if (match_kw(p, "IF")) {
            match_kw(p, "NOT");
            match_kw(p, "EXISTS");
        }
        if (p->cur.kind == STK_IDENT) {
            idx->name = p->cur.text;
            advance(p);
        }
        if (match_kw(p, "ON") && p->cur.kind == STK_IDENT) {
            idx->table_name = p->cur.text;
            advance(p);
        }
        parse_indexed_col_list(p, idx->cols, idx->desc, &idx->col_count);
        if (match_kw(p, "WHERE")) {
            idx->is_partial = true;
            while (p->cur.kind != STK_SEMI && p->cur.kind != STK_EOF) advance(p);
        }
        match_tok(p, STK_SEMI);
    } else {
        while (p->cur.kind != STK_SEMI && p->cur.kind != STK_EOF) advance(p);
        match_tok(p, STK_SEMI);
    }
}

void parse_sqlite_ddl(const char *sql, uint32_t len, SchemaCatalog *cat) {
    DdlParser p;
    sql_lexer_init(&p.lex, sql, len);
    p.cat = cat;
    advance(&p);

    while (p.cur.kind != STK_EOF) {
        if (match_tok(&p, STK_SEMI)) continue;
        if (match_kw(&p, "CREATE")) {
            parse_create_stmt(&p);
        } else {
            cat->parse_errors++;
            while (p.cur.kind != STK_SEMI && p.cur.kind != STK_EOF) advance(&p);
        }
    }
}

static bool sql_str_eq_str(SqlStr a, SqlStr b) {
    if (a.len != b.len) return false;
    for (uint32_t i = 0; i < a.len; i++) {
        char ca = a.ptr[i];
        char cb = b.ptr[i];
        if (ca >= 'a' && ca <= 'z') ca = (char)(ca - 32);
        if (cb >= 'a' && cb <= 'z') cb = (char)(cb - 32);
        if (ca != cb) return false;
    }
    return true;
}

typedef uint32_t (*PlanCostFn)(const TableDef *, const IndexDef *, uint32_t, bool);

static uint32_t cost_table_scan(const TableDef *t, const IndexDef *idx, uint32_t matched, bool has_order) {
    (void)idx;
    (void)matched;
    return 1000u + t->col_count * 10u + (has_order ? 500u : 0u);
}

static uint32_t cost_index_search(const TableDef *t, const IndexDef *idx, uint32_t matched, bool covering) {
    (void)t;
    uint32_t base = covering ? 20u : 45u;
    if (idx && idx->is_unique && matched == idx->col_count) base -= 10u;
    return base + (matched > 0 ? 10u / matched : 50u);
}

ExplainPlan explain_select_query(const SchemaCatalog *cat, const char *sql, uint32_t len) {
    ExplainPlan plan;
    memset(&plan, 0, sizeof(plan));

    SqlLexer lex;
    sql_lexer_init(&lex, sql, len);
    SqlToken tok = sql_lexer_next(&lex);

    SqlStr proj_cols[8];
    uint32_t proj_cnt = 0;
    bool select_star = false;

    if (tok.kind == STK_IDENT && sql_str_eq_ci(tok.text, "SELECT")) {
        tok = sql_lexer_next(&lex);
        while (tok.kind != STK_EOF && !(tok.kind == STK_IDENT && sql_str_eq_ci(tok.text, "FROM"))) {
            if (tok.kind == STK_STAR) select_star = true;
            else if (tok.kind == STK_IDENT && proj_cnt < 8) proj_cols[proj_cnt++] = tok.text;
            tok = sql_lexer_next(&lex);
        }
    }
    if (tok.kind == STK_IDENT && sql_str_eq_ci(tok.text, "FROM")) {
        tok = sql_lexer_next(&lex);
        if (tok.kind == STK_IDENT) {
            plan.table_name = tok.text;
            tok = sql_lexer_next(&lex);
        }
    }

    SqlStr eq_cols[8];
    uint32_t eq_cnt = 0;
    bool has_order = false;
    while (tok.kind != STK_EOF) {
        if (tok.kind == STK_IDENT && sql_str_eq_ci(tok.text, "ORDER")) {
            has_order = true;
        } else if (tok.kind == STK_IDENT) {
            SqlStr cand = tok.text;
            SqlToken nxt = sql_lexer_next(&lex);
            if (nxt.kind == STK_EQ || nxt.kind == STK_LT || nxt.kind == STK_GT ||
                nxt.kind == STK_LE || nxt.kind == STK_GE) {
                if (eq_cnt < 8) eq_cols[eq_cnt++] = cand;
            }
            tok = nxt;
            continue;
        }
        tok = sql_lexer_next(&lex);
    }

    const TableDef *tbl = NULL;
    for (uint32_t i = 0; i < cat->table_count; i++) {
        if (sql_str_eq_str(cat->tables[i].name, plan.table_name)) {
            tbl = &cat->tables[i];
            break;
        }
    }
    if (!tbl) return plan;

    // Indirect dispatch table to exercise Wasm reference-types table/call_indirect
    PlanCostFn cost_fns[2] = {cost_table_scan, cost_index_search};

    plan.op = PLAN_SCAN;
    plan.est_cost = cost_fns[0](tbl, NULL, 0, has_order);
    plan.uses_temp_btree = has_order;

    // Check single-column INTEGER PRIMARY KEY (rowid alias)
    for (uint32_t c = 0; c < tbl->col_count; c++) {
        if (tbl->cols[c].is_pk && tbl->cols[c].affinity == AFF_INTEGER && !tbl->without_rowid) {
            for (uint32_t q = 0; q < eq_cnt; q++) {
                if (sql_str_eq_str(tbl->cols[c].name, eq_cols[q])) {
                    plan.op = PLAN_SEARCH_ROWID;
                    plan.matched_cols = 1;
                    plan.est_cost = 12;
                    plan.uses_temp_btree = false;
                    return plan;
                }
            }
        }
    }

    // Check indexes for prefix matches & covering index capability
    for (uint32_t i = 0; i < cat->index_count; i++) {
        const IndexDef *idx = &cat->indexes[i];
        if (!sql_str_eq_str(idx->table_name, tbl->name) || idx->is_partial) continue;
        uint32_t prefix = 0;
        for (uint32_t k = 0; k < idx->col_count; k++) {
            bool found = false;
            for (uint32_t q = 0; q < eq_cnt; q++) {
                if (sql_str_eq_str(idx->cols[k], eq_cols[q])) {
                    found = true;
                    break;
                }
            }
            if (!found) break;
            prefix++;
        }
        if (prefix > 0) {
            bool covering = !select_star && proj_cnt > 0;
            for (uint32_t pcol = 0; covering && pcol < proj_cnt; pcol++) {
                bool in_idx = false;
                for (uint32_t k = 0; k < idx->col_count; k++) {
                    if (sql_str_eq_str(proj_cols[pcol], idx->cols[k])) {
                        in_idx = true;
                        break;
                    }
                }
                if (!in_idx) covering = false;
            }
            uint32_t cand_cost = cost_fns[1](tbl, idx, prefix, covering);
            if (cand_cost < plan.est_cost) {
                plan.op = covering ? PLAN_COVERING_INDEX : PLAN_SEARCH_INDEX;
                plan.index_name = idx->name;
                plan.matched_cols = prefix;
                plan.est_cost = cand_cost;
                plan.uses_temp_btree = has_order && prefix < idx->col_count;
            }
        }
    }

    return plan;
}
