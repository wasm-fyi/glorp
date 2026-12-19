module main;

import diff_ast;
import corpus;

fn ulong fnv1a_u64(ulong h, ulong v) @inline {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xff;
        h *= 1099511628211;
    }
    return h;
}

fn long sign_extend_op(ichar op) @noinline {
    return (long)op;
}

fn long sign_extend_sim(short sim) @noinline {
    return (long)sim;
}

fn ulong run_kat() {
    usz len = corpus::build_kat_diff();
    int fc = diff_ast::parse_git_diff(&corpus::g_diff_buf[0], len);
    if (fc != 2) return 0xDEAD0001;

    diff_ast::FileDiff* f0 = &diff_ast::g_ast.files[0];
    if (f0.kind != diff_ast::KIND_RENAMED || f0.similarity != 92) return 0xDEAD0002;
    if (f0.old_mode != 0o100644 || f0.new_mode != 0o100755) return 0xDEAD0003;
    if (f0.total_adds != 2 || f0.total_dels != 1 || !f0.no_eol_new) return 0xDEAD0004;

    diff_ast::FileDiff* f1 = &diff_ast::g_ast.files[1];
    if (!f1.is_binary || f1.binary_bytes != 128) return 0xDEAD0005;

    usz bad_len = corpus::build_bad_kat_diff();
    if (diff_ast::parse_git_diff(&corpus::g_diff_buf[0], bad_len) != -1) return 0xDEAD0006;

    return 0;
}

fn ulong hash_ast(ulong h) {
    h = fnv1a_u64(h, (ulong)diff_ast::g_ast.file_count);
    h = fnv1a_u64(h, (ulong)diff_ast::g_ast.hunk_count);
    h = fnv1a_u64(h, (ulong)diff_ast::g_ast.line_count);
    for (uint i = 0; i < diff_ast::g_ast.file_count; i++) {
        diff_ast::FileDiff* f = &diff_ast::g_ast.files[i];
        h = fnv1a_u64(h, (ulong)f.kind);
        h = fnv1a_u64(h, (ulong)f.old_mode ^ ((ulong)f.new_mode << 24));
        h = fnv1a_u64(h, (ulong)sign_extend_sim(f.similarity));
        h = fnv1a_u64(h, f.is_binary ? (ulong)f.binary_bytes | 0x80000000 : 0);
        h = fnv1a_u64(h, ((ulong)f.total_adds << 32) | (ulong)f.total_dels);
        h = fnv1a_u64(h, ((ulong)f.old_sha_prefix << 32) | (ulong)f.new_sha_prefix);
        for (uint j = 0; j < f.old_path.len; j++) {
            h = fnv1a_u64(h, (ulong)diff_ast::g_ast.pool[f.old_path.off + j]);
        }
        for (uint j = 0; j < f.new_path.len; j++) {
            h = fnv1a_u64(h, (ulong)diff_ast::g_ast.pool[f.new_path.off + j]);
        }
    }
    long net_delta = 0;
    for (uint i = 0; i < diff_ast::g_ast.line_count; i++) {
        diff_ast::DiffLine* dl = &diff_ast::g_ast.lines[i];
        net_delta += sign_extend_op(dl.op);
        h = fnv1a_u64(h, (ulong)dl.hash32 ^ ((ulong)dl.old_line << 32) ^ ((ulong)dl.new_line << 48));
    }
    h = fnv1a_u64(h, (ulong)net_delta);
    return h;
}

fn ulong benchmark() @export("benchmark") {
    ulong kat = run_kat();
    if (kat != 0) return kat;

    ulong h = 14695981039346656037;
    for (uint round = 0; round < 12; round++) {
        usz len = corpus::build_proc_diff(0x9E3779B97F4A7C15 ^ ((ulong)round * 0xBF58476D1CE4E5B9), 36);
        int rc = diff_ast::parse_git_diff(&corpus::g_diff_buf[0], len);
        if (rc < 0) return 0xDEAD0010;
        h = hash_ast(h);
    }
    return h;
}
