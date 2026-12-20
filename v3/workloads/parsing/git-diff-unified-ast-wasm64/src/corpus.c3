module corpus;

import mem;

const usz DIFF_BUF_CAP = 65536;
char[DIFF_BUF_CAP] g_diff_buf;

struct DiffWriter {
    usz pos;
}

fn void w_reset(DiffWriter* w) {
    w.pos = 0;
}

fn void w_str(DiffWriter* w, char* s, usz len) {
    if (w.pos + len > DIFF_BUF_CAP) return;
    mem::memcpy(&g_diff_buf[w.pos], s, len);
    w.pos += len;
}

fn void w_cstr(DiffWriter* w, char* s) {
    usz len = 0;
    while (s[len] != 0) len++;
    w_str(w, s, len);
}

fn void w_u32(DiffWriter* w, uint v) {
    if (v == 0) {
        w_str(w, "0", 1);
        return;
    }
    char[12] tmp;
    usz n = 0;
    uint x = v;
    while (x > 0) {
        tmp[n++] = (char)('0' + (x % 10));
        x /= 10;
    }
    for (usz i = n; i > 0; i--) {
        if (w.pos < DIFF_BUF_CAP) {
            g_diff_buf[w.pos++] = tmp[i - 1];
        }
    }
}

fn ulong splitmix64(ulong* state) @inline {
    *state += 0x9e3779b97f4a7c15;
    ulong z = *state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn usz build_kat_diff() {
    DiffWriter w;
    w_reset(&w);
    w_cstr(&w,
        "diff --git a/src/legacy_parser.c b/src/modern_parser.c\n"
        "old mode 100644\n"
        "new mode 100755\n"
        "similarity index 92%\n"
        "rename from src/legacy_parser.c\n"
        "rename to src/modern_parser.c\n"
        "index a1b2c3d..e4f5678\n"
        "--- a/src/legacy_parser.c\n"
        "+++ b/src/modern_parser.c\n"
        "@@ -1 +1,2 @@ int parse_hdr(const char *s)\n"
        "-    return old_parse(s);\n"
        "+    if (!s) return -1;\n"
        "+    return simd_parse(s);\n"
        "\\ No newline at end of file\n"
        "diff --git a/assets/icon.png b/assets/icon.png\n"
        "index 1122334..5566778 100644\n"
        "GIT binary patch\n"
        "literal 128\n"
        "zcmV-?0D8p@P)<h;3K|Lk000e1NJLTq000mG000mO1^@s6AM^iV00001b5ch_0Itp)\n"
        "\n"
    );
    return w.pos;
}

fn usz build_bad_kat_diff() {
    DiffWriter w;
    w_reset(&w);
    w_cstr(&w,
        "diff --git a/foo.c b/foo.c\n"
        "--- a/foo.c\n"
        "+++ b/foo.c\n"
        "@@ -1,3 +1,2 @@\n"
        "-only_one_line\n"
        "+new_line\n"
    );
    return w.pos;
}

fn usz build_proc_diff(ulong seed, uint num_files) {
    DiffWriter w;
    w_reset(&w);
    ulong rng = seed;

    char*[4] dirs = { "src/engine", "src/parser", "pkg/net", "tools/cli" };
    char*[4] exts = { ".c", ".rs", ".go", ".sql" };

    for (uint f = 0; f < num_files; f++) {
        ulong r = splitmix64(&rng);
        uint kind = (uint)(r % 5);
        char* dir = dirs[(r >> 4) & 3];
        char* ext = exts[(r >> 6) & 3];

        w_cstr(&w, "diff --git a/");
        w_cstr(&w, dir);
        w_cstr(&w, "/mod_");
        w_u32(&w, f);
        w_cstr(&w, ext);
        w_cstr(&w, " b/");
        w_cstr(&w, dir);
        w_cstr(&w, "/");
        if (kind == 2) w_cstr(&w, "renamed_");
        w_cstr(&w, "mod_");
        w_u32(&w, f);
        w_cstr(&w, ext);
        w_cstr(&w, "\n");

        if (kind == 1) {
            w_cstr(&w, "new file mode 100644\nindex 0000000..8f9a1b2\n--- /dev/null\n+++ b/");
            w_cstr(&w, dir);
            w_cstr(&w, "/mod_");
            w_u32(&w, f);
            w_cstr(&w, ext);
            w_cstr(&w, "\n@@ -0,0 +1,4 @@\n");
            for (uint l = 0; l < 4; l++) {
                w_cstr(&w, "+// generated line ");
                w_u32(&w, l);
                w_cstr(&w, "\n");
            }
        } else if (kind == 2) {
            w_cstr(&w, "old mode 100644\nnew mode 100755\nsimilarity index 88%\nrename from ");
            w_cstr(&w, dir);
            w_cstr(&w, "/mod_");
            w_u32(&w, f);
            w_cstr(&w, ext);
            w_cstr(&w, "\nrename to ");
            w_cstr(&w, dir);
            w_cstr(&w, "/renamed_mod_");
            w_u32(&w, f);
            w_cstr(&w, ext);
            w_cstr(&w, "\nindex 1234567..89abcde\n--- a/");
            w_cstr(&w, dir);
            w_cstr(&w, "/mod_");
            w_u32(&w, f);
            w_cstr(&w, ext);
            w_cstr(&w, "\n+++ b/");
            w_cstr(&w, dir);
            w_cstr(&w, "/renamed_mod_");
            w_u32(&w, f);
            w_cstr(&w, ext);
            w_cstr(&w, "\n@@ -12,4 +12,5 @@ fn process(buf)\n");
            w_cstr(&w, "     let x = 0;\n");
            w_cstr(&w, "-    return legacy_step(x);\n");
            w_cstr(&w, "+    let y = simd_step(x);\n");
            w_cstr(&w, "+    return y + 1;\n");
            w_cstr(&w, " }\n");
            w_cstr(&w, " // end\n");
        } else if (kind == 3) {
            w_cstr(&w, "deleted file mode 100644\nindex 7654321..0000000\n--- a/");
            w_cstr(&w, dir);
            w_cstr(&w, "/mod_");
            w_u32(&w, f);
            w_cstr(&w, ext);
            w_cstr(&w, "\n+++ /dev/null\n@@ -1,3 +0,0 @@\n-old_a\n-old_b\n-old_c\n");
        } else if (kind == 4) {
            w_cstr(&w, "index 4455667..99aabb0 100644\nBinary files a/");
            w_cstr(&w, dir);
            w_cstr(&w, "/mod_");
            w_u32(&w, f);
            w_cstr(&w, ext);
            w_cstr(&w, " and b/");
            w_cstr(&w, dir);
            w_cstr(&w, "/mod_");
            w_u32(&w, f);
            w_cstr(&w, ext);
            w_cstr(&w, " differ\n");
        } else {
            w_cstr(&w, "index abcdef0..1122334 100644\n--- a/");
            w_cstr(&w, dir);
            w_cstr(&w, "/mod_");
            w_u32(&w, f);
            w_cstr(&w, ext);
            w_cstr(&w, "\n+++ b/");
            w_cstr(&w, dir);
            w_cstr(&w, "/mod_");
            w_u32(&w, f);
            w_cstr(&w, ext);
            w_cstr(&w, "\n@@ -20,4 +20,4 @@ void tick(void)\n");
            w_cstr(&w, "     ctx->seq++;\n");
            w_cstr(&w, "-    ctx->mode = 0;\n");
            w_cstr(&w, "+    ctx->mode = ");
            w_u32(&w, (uint)((r >> 10) & 255));
            w_cstr(&w, ";\n");
            w_cstr(&w, "     flush(ctx);\n");
            w_cstr(&w, " }\n");
            w_cstr(&w, "@@ -95,3 +95,4 @@ void finish(void)\n");
            w_cstr(&w, "     close(ctx);\n");
            w_cstr(&w, "+    audit_log(ctx->seq);\n");
            w_cstr(&w, "     free(ctx);\n");
            w_cstr(&w, " }\n");
        }
    }
    return w.pos;
}
