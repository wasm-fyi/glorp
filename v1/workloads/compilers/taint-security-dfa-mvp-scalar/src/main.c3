module main;

import ir;
import analyzer;
import corpus;

ir::ProgramIR g_prog;
analyzer::AnalyzerState g_state;

fn ulong fnv1a64_u64(ulong h, ulong v) {
    h ^= v;
    h *= 1099511628211;
    return h;
}

fn ulong hash_results(ulong h, analyzer::AnalyzerState* st) {
    h = fnv1a64_u64(h, (ulong)st.summary_count);
    h = fnv1a64_u64(h, (ulong)st.finding_count);
    h = fnv1a64_u64(h, (ulong)st.scc_count);
    h = fnv1a64_u64(h, (ulong)st.paths_analyzed);
    h = fnv1a64_u64(h, (ulong)st.sanitized_checks);

    for (uint i = 0; i < st.summary_count; i++) {
        analyzer::SummaryEntry* se = &st.summaries[i];
        h = fnv1a64_u64(h, (ulong)se.func_id);
        h = fnv1a64_u64(h, (ulong)se.ret_taint);
        h = fnv1a64_u64(h, (ulong)se.sink_violations);
    }
    for (uint i = 0; i < st.finding_count; i++) {
        analyzer::Finding* f = &st.findings[i];
        h = fnv1a64_u64(h, (ulong)f.caller_ctx_func);
        h = fnv1a64_u64(h, (ulong)f.func_id);
        h = fnv1a64_u64(h, (ulong)f.stmt_idx);
        h = fnv1a64_u64(h, (ulong)f.sink);
        h = fnv1a64_u64(h, (ulong)f.leaked_sources);
    }
    return h;
}

fn ulong benchmark() @export("benchmark") {
    ulong h = 14695981039346656037;

    corpus::build_web_service(&g_prog);
    analyzer::run_analysis(&g_prog, &g_state);
    h = hash_results(h, &g_state);

    corpus::build_cli_daemon(&g_prog);
    analyzer::run_analysis(&g_prog, &g_state);
    h = hash_results(h, &g_state);

    return h;
}
