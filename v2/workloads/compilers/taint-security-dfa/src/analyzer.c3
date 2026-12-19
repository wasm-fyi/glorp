module analyzer;

import ir;

const uint MAX_SUMMARIES = 128;
const uint MAX_FINDINGS  = 64;
const uint MAX_CALL_DEPTH = 12;

struct SummaryEntry {
    bool valid;
    uint func_id;
    uint[4] arg_taints;
    uint ret_taint;
    uint sink_violations;
    bool in_progress;
}

struct Finding {
    uint caller_ctx_func;
    uint func_id;
    uint stmt_idx;
    ir::SinkKind sink;
    uint leaked_sources;
}

struct AnalyzerState {
    SummaryEntry[MAX_SUMMARIES] summaries;
    uint summary_count;
    Finding[MAX_FINDINGS] findings;
    uint finding_count;
    uint[ir::MAX_FUNCS] scc_index;
    uint[ir::MAX_FUNCS] scc_low;
    bool[ir::MAX_FUNCS] on_stack;
    uint[ir::MAX_FUNCS] tarjan_stack;
    uint stack_top;
    uint scc_counter;
    uint scc_count;
    uint paths_analyzed;
    uint sanitized_checks;
}

alias TransferFn = fn uint(uint, uint);

fn uint op_combine_taint(uint a, uint b) {
    uint srcs = (a | b) & 0xFF;
    if (srcs == 0) return 0;
    // Sanitized only for sinks where BOTH operands are cleared (or clean)
    uint clr_a = (a & 0xFF) == 0 ? ir::CLEAR_ALL : (a & 0xFF00);
    uint clr_b = (b & 0xFF) == 0 ? ir::CLEAR_ALL : (b & 0xFF00);
    return srcs | (clr_a & clr_b);
}

fn uint op_sanitize_taint(uint val, uint clear_mask) {
    uint srcs = val & 0xFF;
    if (srcs == 0) return 0;
    if (clear_mask == ir::CLEAR_ALL) return 0;
    return val | (clear_mask & 0xFF00);
}

fn uint sink_required_clear(ir::SinkKind sk) {
    switch (sk) {
        case ir::SinkKind.SINK_SQL_EXEC:   return ir::CLEAR_SQL;
        case ir::SinkKind.SINK_SHELL_EXEC: return ir::CLEAR_SHELL;
        case ir::SinkKind.SINK_PATH_OPEN:  return ir::CLEAR_PATH;
        case ir::SinkKind.SINK_HTML_WRITE: return ir::CLEAR_HTML;
    }
}

// Indirect function-pointer table (exercises Wasm2 reference-types table/call_indirect)
TransferFn[2] g_transfer_ops = { &op_combine_taint, &op_sanitize_taint };

fn void reset_analyzer(AnalyzerState* st) {
    *st = {};
}

fn void tarjan_dfs(ir::ProgramIR* prog, AnalyzerState* st, uint u) {
    st.scc_index[u] = st.scc_counter;
    st.scc_low[u] = st.scc_counter;
    st.scc_counter++;
    st.tarjan_stack[st.stack_top++] = u;
    st.on_stack[u] = true;

    ir::FunctionIR* f = &prog.funcs[u];
    for (uint i = 0; i < f.stmt_count; i++) {
        if (f.stmts[i].op == ir::OpKind.OP_CALL) {
            uint v = f.stmts[i].mask_or_callee;
            if (v < prog.func_count) {
                if (st.scc_index[v] == 0) {
                    tarjan_dfs(prog, st, v);
                    if (st.scc_low[v] < st.scc_low[u]) st.scc_low[u] = st.scc_low[v];
                } else if (st.on_stack[v]) {
                    if (st.scc_index[v] < st.scc_low[u]) st.scc_low[u] = st.scc_index[v];
                }
            }
        }
    }

    if (st.scc_low[u] == st.scc_index[u]) {
        st.scc_count++;
        while (st.stack_top > 0) {
            uint w = st.tarjan_stack[--st.stack_top];
            st.on_stack[w] = false;
            if (w == u) break;
        }
    }
}

fn int find_summary(AnalyzerState* st, uint fid, uint[4] args) {
    for (uint i = 0; i < st.summary_count; i++) {
        SummaryEntry* e = &st.summaries[i];
        if (e.func_id == fid &&
            e.arg_taints[0] == args[0] &&
            e.arg_taints[1] == args[1] &&
            e.arg_taints[2] == args[2] &&
            e.arg_taints[3] == args[3]) {
            return (int)i;
        }
    }
    return -1;
}

fn void record_finding(AnalyzerState* st, uint caller_ctx, uint fid, uint stmt_idx, ir::SinkKind sink, uint leaked) {
    for (uint i = 0; i < st.finding_count; i++) {
        Finding* f = &st.findings[i];
        if (f.caller_ctx_func == caller_ctx && f.func_id == fid && f.stmt_idx == stmt_idx && f.sink == sink) {
            f.leaked_sources |= leaked;
            return;
        }
    }
    if (st.finding_count < MAX_FINDINGS) {
        Finding* f = &st.findings[st.finding_count++];
        f.caller_ctx_func = caller_ctx;
        f.func_id = fid;
        f.stmt_idx = stmt_idx;
        f.sink = sink;
        f.leaked_sources = leaked;
    }
}

fn uint analyze_context(ir::ProgramIR* prog, AnalyzerState* st, uint fid, uint[4] args, uint caller_ctx, uint depth) {
    if (fid >= prog.func_count || depth >= MAX_CALL_DEPTH) return 0;

    int existing = find_summary(st, fid, args);
    if (existing >= 0) {
        SummaryEntry* se = &st.summaries[existing];
        if (se.valid || se.in_progress) {
            return se.ret_taint;
        }
    }

    uint slot = st.summary_count;
    if (slot < MAX_SUMMARIES) {
        st.summary_count++;
        SummaryEntry* se = &st.summaries[slot];
        se.valid = false;
        se.in_progress = true;
        se.func_id = fid;
        se.arg_taints = args;
        se.ret_taint = 0;
        se.sink_violations = 0;
    }

    // Iterate to fixpoint if recursive cycle exists
    uint ret_val = 0;
    uint prev_ret = 0xFFFFFFFF;
    uint max_iters = 3;

    for (uint iter = 0; iter < max_iters; iter++) {
        uint[ir::MAX_REGS] regs;
        uint[ir::MAX_FIELDS] fields;
        for (uint r = 0; r < ir::MAX_REGS; r++) regs[r] = 0;
        for (uint fl = 0; fl < ir::MAX_FIELDS; fl++) fields[fl] = 0;

        ir::FunctionIR* fn_ir = &prog.funcs[fid];
        for (uint p = 0; p < fn_ir.num_params && p < 4; p++) {
            regs[p] = args[p];
        }

        uint local_ret = 0;
        for (uint i = 0; i < fn_ir.stmt_count; i++) {
            ir::Stmt* s = &fn_ir.stmts[i];
            st.paths_analyzed++;
            switch (s.op) {
                case ir::OpKind.OP_SOURCE:
                    regs[(uint)s.dst] = s.mask_or_callee & 0xFF;
                case ir::OpKind.OP_COPY:
                    regs[(uint)s.dst] = regs[(uint)s.src1];
                case ir::OpKind.OP_COMBINE:
                    regs[(uint)s.dst] = g_transfer_ops[0](regs[(uint)s.src1], regs[(uint)s.src2]);
                case ir::OpKind.OP_STORE_FIELD:
                    fields[(uint)s.field_idx % ir::MAX_FIELDS] = g_transfer_ops[0](
                        fields[(uint)s.field_idx % ir::MAX_FIELDS],
                        regs[(uint)s.src1]
                    );
                case ir::OpKind.OP_LOAD_FIELD:
                    regs[(uint)s.dst] = fields[(uint)s.field_idx % ir::MAX_FIELDS];
                case ir::OpKind.OP_SANITIZE:
                    regs[(uint)s.dst] = g_transfer_ops[1](regs[(uint)s.src1], s.mask_or_callee);
                case ir::OpKind.OP_CALL:
                    uint[4] call_args = {
                        regs[(uint)s.src1],
                        regs[(uint)s.src2],
                        regs[(uint)s.arg2],
                        regs[(uint)s.arg3]
                    };
                    regs[(uint)s.dst] = analyze_context(prog, st, s.mask_or_callee, call_args, fid, depth + 1);
                case ir::OpKind.OP_SINK:
                    uint tv = regs[(uint)s.src1];
                    uint srcs = tv & 0xFF;
                    if (srcs != 0) {
                        ir::SinkKind sk = (ir::SinkKind)s.mask_or_callee;
                        uint req_clr = sink_required_clear(sk);
                        if ((tv & req_clr) == 0) {
                            record_finding(st, caller_ctx, fid, i, sk, srcs);
                            if (slot < MAX_SUMMARIES) {
                                st.summaries[slot].sink_violations++;
                            }
                        } else {
                            st.sanitized_checks++;
                        }
                    } else {
                        st.sanitized_checks++;
                    }
                case ir::OpKind.OP_RET:
                    local_ret = g_transfer_ops[0](local_ret, regs[(uint)s.src1]);
            }
        }
        ret_val = local_ret;
        if (slot < MAX_SUMMARIES) {
            st.summaries[slot].ret_taint = ret_val;
        }
        if (ret_val == prev_ret) break;
        prev_ret = ret_val;
    }

    if (slot < MAX_SUMMARIES) {
        st.summaries[slot].in_progress = false;
        st.summaries[slot].valid = true;
    }
    return ret_val;
}

fn void run_analysis(ir::ProgramIR* prog, AnalyzerState* st) {
    reset_analyzer(st);
    st.scc_counter = 1;
    for (uint i = 0; i < prog.func_count; i++) {
        if (st.scc_index[i] == 0) {
            tarjan_dfs(prog, st, i);
        }
    }
    for (uint i = 0; i < prog.func_count; i++) {
        if (prog.funcs[i].is_entry) {
            uint[4] empty_args = { 0, 0, 0, 0 };
            analyze_context(prog, st, i, empty_args, i, 0);
        }
    }
}
