#include "sql_ir.hpp"
#include <string.h>

namespace sqlvec {

struct SqlLexer {
    const char *p;
    void skip_ws() {
        while (*p == ' ' || *p == '\t' || *p == '\n' || *p == '\r') p++;
    }
    bool match_kw(const char *kw) {
        skip_ws();
        size_t len = strlen(kw);
        for (size_t i = 0; i < len; i++) {
            char a = p[i];
            char b = kw[i];
            if (a >= 'a' && a <= 'z') a -= 32;
            if (b >= 'a' && b <= 'z') b -= 32;
            if (a != b) return false;
        }
        char next = p[len];
        if ((next >= 'a' && next <= 'z') || (next >= 'A' && next <= 'Z') ||
            (next >= '0' && next <= '9') || next == '_') {
            return false;
        }
        p += len;
        return true;
    }
    bool match_ch(char c) {
        skip_ws();
        if (*p == c) { p++; return true; }
        return false;
    }
    bool read_ident(char *buf, size_t cap) {
        skip_ws();
        size_t n = 0;
        while ((*p >= 'a' && *p <= 'z') || (*p >= 'A' && *p <= 'Z') ||
               (*p >= '0' && *p <= '9') || *p == '_') {
            if (n + 1 < cap) buf[n++] = *p;
            p++;
        }
        buf[n] = '\0';
        return n > 0;
    }
    bool read_num(int32_t &iv, float &fv, bool &is_f) {
        skip_ws();
        bool neg = false;
        if (*p == '-') { neg = true; p++; }
        if (*p < '0' || *p > '9') return false;
        int32_t whole = 0;
        while (*p >= '0' && *p <= '9') {
            whole = whole * 10 + (*p - '0');
            p++;
        }
        is_f = false;
        float val = (float)whole;
        if (*p == '.') {
            is_f = true;
            p++;
            float scale = 0.1f;
            float frac = 0.0f;
            while (*p >= '0' && *p <= '9') {
                frac += (float)(*p - '0') * scale;
                scale *= 0.1f;
                p++;
            }
            val += frac;
        }
        if (neg) { whole = -whole; val = -val; }
        iv = whole;
        fv = val;
        return true;
    }
};

static TableId parse_table_name(const char *s) {
    if (strcmp(s, "orders") == 0 || strcmp(s, "o") == 0) return TBL_ORDERS;
    if (strcmp(s, "customer") == 0 || strcmp(s, "c") == 0) return TBL_CUSTOMER;
    return TBL_LINEITEM;
}

static ColId parse_col_name(const char *s, TableId &hint_tbl) {
    if (strncmp(s, "o.", 2) == 0) { hint_tbl = TBL_ORDERS; s += 2; }
    else if (strncmp(s, "l.", 2) == 0) { hint_tbl = TBL_LINEITEM; s += 2; }
    else if (strncmp(s, "c.", 2) == 0) { hint_tbl = TBL_CUSTOMER; s += 2; }

    if (strcmp(s, "orderkey") == 0) return COL_ORDERKEY;
    if (strcmp(s, "partkey") == 0) return COL_PARTKEY;
    if (strcmp(s, "qty") == 0) return COL_QTY;
    if (strcmp(s, "price") == 0) return COL_PRICE;
    if (strcmp(s, "discount") == 0) return COL_DISCOUNT;
    if (strcmp(s, "custkey") == 0) return COL_CUSTKEY;
    if (strcmp(s, "status") == 0) return COL_STATUS;
    if (strcmp(s, "segment") == 0) return COL_SEGMENT;
    return COL_TAX;
}

bool parse_sql_query(const char *sql, ParsedQuery &out) {
    memset(&out, 0, sizeof(out));
    SqlLexer lx{sql};

    if (!lx.match_kw("SELECT")) return false;
    // Scan projection list up to FROM while detecting FMA / CASE / DOT / AGG features
    while (*lx.p && !lx.match_kw("FROM")) {
        if (lx.match_kw("SUM_FMA")) out.agg_kind = AGG_SUM_FMA;
        else if (lx.match_kw("COUNT")) out.agg_kind = AGG_COUNT;
        else if (lx.match_kw("SUM_I32")) out.agg_kind = AGG_SUM_I32;
        else if (lx.match_kw("MAX_I32")) out.agg_kind = AGG_MAX_I32;
        else if (lx.match_kw("CASE_SEL")) {
            out.has_case_select = true;
            int32_t iv = 10; float fv = 0; bool is_f = false;
            if (lx.read_num(iv, fv, is_f)) out.case_thresh = iv;
        } else if (lx.match_kw("DOT_SCORE")) {
            out.has_dot_score = true;
        } else {
            lx.p++;
        }
    }

    char tbl_buf[32];
    if (!lx.read_ident(tbl_buf, sizeof(tbl_buf))) return false;
    out.base_tbl = parse_table_name(tbl_buf);
    // Optional alias
    if (!lx.match_kw("JOIN") && !lx.match_kw("WHERE") && !lx.match_kw("GROUP")) {
        char alias[16];
        const char *save = lx.p;
        if (lx.read_ident(alias, sizeof(alias))) {
            if (strcmp(alias, "JOIN") == 0 || strcmp(alias, "WHERE") == 0 || strcmp(alias, "GROUP") == 0) {
                lx.p = save;
            }
        }
    }

    if (lx.match_kw("JOIN")) {
        out.has_join = true;
        char b_buf[32];
        lx.read_ident(b_buf, sizeof(b_buf));
        out.build_tbl = parse_table_name(b_buf);
        const char *save = lx.p;
        char alias[16];
        if (lx.read_ident(alias, sizeof(alias))) {
            if (strcmp(alias, "ON") == 0) lx.p = save;
        }
        if (lx.match_kw("ON")) {
            char c1[32], c2[32];
            TableId t1 = out.base_tbl, t2 = out.build_tbl;
            lx.skip_ws();
            // read qualified col name (allow '.')
            size_t n = 0;
            while (*lx.p && *lx.p != ' ' && *lx.p != '=' && n + 1 < sizeof(c1)) c1[n++] = *lx.p++;
            c1[n] = '\0';
            lx.match_ch('=');
            lx.skip_ws();
            n = 0;
            while (*lx.p && *lx.p != ' ' && *lx.p != '\n' && n + 1 < sizeof(c2)) c2[n++] = *lx.p++;
            c2[n] = '\0';
            ColId col1 = parse_col_name(c1, t1);
            ColId col2 = parse_col_name(c2, t2);
            if (t1 == out.base_tbl) {
                out.join_probe_col = col1;
                out.join_build_col = col2;
            } else {
                out.join_probe_col = col2;
                out.join_build_col = col1;
            }
        }
    }

    if (lx.match_kw("WHERE")) {
        while (*lx.p && out.pred_count < 6) {
            lx.skip_ws();
            const char *save = lx.p;
            if (lx.match_kw("GROUP") || lx.match_kw("ORDER")) {
                lx.p = save;
                break;
            }
            char cname[32];
            size_t n = 0;
            while (*lx.p && *lx.p != ' ' && *lx.p != '>' && *lx.p != '<' && *lx.p != '=' && n + 1 < sizeof(cname)) {
                cname[n++] = *lx.p++;
            }
            cname[n] = '\0';
            if (n == 0) break;

            TableId ptbl = out.base_tbl;
            ColId pcol = parse_col_name(cname, ptbl);

            FilterOp fop = F_EQ;
            lx.skip_ws();
            if (lx.p[0] == '>' && lx.p[1] == '=') { fop = F_GE; lx.p += 2; }
            else if (*lx.p == '>') { fop = F_GT; lx.p++; }
            else if (*lx.p == '<') { fop = F_LT; lx.p++; }
            else if (*lx.p == '=') { fop = F_EQ; lx.p++; }

            int32_t iv = 0;
            float fv = 0.0f;
            bool is_f = false;
            lx.read_num(iv, fv, is_f);
            out.preds[out.pred_count++] = PredExpr{ptbl, pcol, fop, iv, fv, is_f};

            if (!lx.match_kw("AND")) break;
        }
    }

    if (lx.match_kw("GROUP")) {
        lx.match_kw("BY");
        char gname[32];
        lx.skip_ws();
        size_t n = 0;
        while (*lx.p && *lx.p != ' ' && *lx.p != '\n' && *lx.p != ';' && n + 1 < sizeof(gname)) {
            gname[n++] = *lx.p++;
        }
        gname[n] = '\0';
        TableId dummy = out.base_tbl;
        out.has_group_by = true;
        out.group_col = parse_col_name(gname, dummy);
    }

    return true;
}

void compile_to_vector_dag(const ParsedQuery &q, CompiledPlan &plan) {
    memset(&plan, 0, sizeof(plan));

    auto emit = [&](PipelineStage &st, VecOp op, uint8_t tbl, uint8_t col, uint8_t aux, int32_t imm_i, float imm_f) {
        if (st.insn_count < 16) {
            st.insns[st.insn_count++] = VecInsn{op, tbl, col, aux, imm_i, imm_f};
        }
    };

    // Stage 0 (if join): Build hash table on build_tbl with pushed predicates
    if (q.has_join) {
        PipelineStage &build_st = plan.stages[plan.stage_count++];
        build_st.scan_tbl = q.build_tbl;
        emit(build_st, OP_SCAN_BATCH, q.build_tbl, 0, 0, 0, 0.0f);
        for (uint32_t i = 0; i < q.pred_count; i++) {
            if (q.preds[i].tbl == q.build_tbl) {
                plan.pushed_predicates++;
                emit(build_st, q.preds[i].is_float ? OP_FILTER_F32 : OP_FILTER_I32,
                     q.build_tbl, q.preds[i].col, q.preds[i].op, q.preds[i].imm_i32, q.preds[i].imm_f32);
            }
        }
        emit(build_st, OP_HASH_BUILD, q.build_tbl, q.join_build_col, 0, 0, 0.0f);
        emit(build_st, OP_END, 0, 0, 0, 0, 0.0f);
    }

    // Main probe/scan pipeline stage
    PipelineStage &st = plan.stages[plan.stage_count++];
    st.scan_tbl = q.base_tbl;
    emit(st, OP_SCAN_BATCH, q.base_tbl, 0, 0, 0, 0.0f);
    for (uint32_t i = 0; i < q.pred_count; i++) {
        if (q.preds[i].tbl == q.base_tbl) {
            plan.pushed_predicates++;
            emit(st, q.preds[i].is_float ? OP_FILTER_F32 : OP_FILTER_I32,
                 q.base_tbl, q.preds[i].col, q.preds[i].op, q.preds[i].imm_i32, q.preds[i].imm_f32);
        }
    }
    if (q.has_join) {
        emit(st, OP_HASH_PROBE, q.base_tbl, q.join_probe_col, 0, 0, 0.0f);
    }
    if (q.agg_kind == AGG_SUM_FMA) {
        emit(st, OP_EVAL_REVENUE_FMA, q.base_tbl, 0, 0, 0, 0.0f);
        emit(st, OP_EVAL_TRUNC_QUANT, q.base_tbl, 0, 0, 0, 0.0f);
        plan.fma_ops_emitted++;
    }
    if (q.has_case_select) {
        emit(st, OP_EVAL_CASE_SELECT, q.base_tbl, 0, 0, q.case_thresh, 0.0f);
    }
    if (q.has_dot_score) {
        emit(st, OP_EVAL_DOT_SCORE, q.base_tbl, 0, 0, 0, 0.0f);
    }
    emit(st, OP_HASH_AGG, q.base_tbl, q.has_group_by ? (uint8_t)q.group_col : 0xffu, (uint8_t)q.agg_kind, 0, 0.0f);
    emit(st, OP_END, 0, 0, 0, 0, 0.0f);
}

} // namespace sqlvec
