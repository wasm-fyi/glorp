module diff_ast;

import mem;

const usz MAX_FILES = 64;
const usz MAX_HUNKS = 512;
const usz MAX_LINES = 4096;
const usz PATH_POOL_CAP = 16384;

const uint KIND_MODIFIED  = 0;
const uint KIND_ADDED     = 1;
const uint KIND_DELETED   = 2;
const uint KIND_RENAMED   = 3;
const uint KIND_COPIED    = 4;
const uint KIND_MODE_ONLY = 5;

const ichar OP_CONTEXT = 0;
const ichar OP_ADD     = 1;
const ichar OP_DEL     = -1;

struct Span {
    uint off;
    uint len;
}

struct DiffLine {
    ichar op;       // -1 = '-', 0 = ' ', +1 = '+' (exercising sign-extension)
    uint old_line;
    uint new_line;
    uint hash32;
    uint text_len;
}

struct Hunk {
    uint old_start;
    uint old_count;
    uint new_start;
    uint new_count;
    Span ctx_header;
    uint line_start;
    uint line_count;
    uint adds;
    uint dels;
    uint ctxs;
}

struct FileDiff {
    uint kind;
    Span old_path;
    Span new_path;
    uint old_mode;
    uint new_mode;
    short similarity;   // -1 if N/A, else 0..100
    bool is_binary;
    uint binary_bytes;
    bool no_eol_old;
    bool no_eol_new;
    uint hunk_start;
    uint hunk_count;
    uint total_adds;
    uint total_dels;
    uint old_sha_prefix;
    uint new_sha_prefix;
}

struct DiffAst {
    FileDiff[MAX_FILES] files;
    uint file_count;
    Hunk[MAX_HUNKS] hunks;
    uint hunk_count;
    DiffLine[MAX_LINES] lines;
    uint line_count;
    char[PATH_POOL_CAP] pool;
    uint pool_len;
}

DiffAst g_ast;

fn void ast_reset() {
    g_ast.file_count = 0;
    g_ast.hunk_count = 0;
    g_ast.line_count = 0;
    g_ast.pool_len = 0;
}

fn Span intern_slice(char* s, usz len) {
    if (len == 0 || (usz)g_ast.pool_len + len > PATH_POOL_CAP) {
        return { 0, 0 };
    }
    uint off = g_ast.pool_len;
    mem::memcpy(&g_ast.pool[off], s, len);
    g_ast.pool_len += (uint)len;
    return { off, (uint)len };
}

fn bool starts_with(char* s, usz len, char* prefix, usz plen) @inline {
    if (len < plen) return false;
    for (usz i = 0; i < plen; i++) {
        if (s[i] != prefix[i]) return false;
    }
    return true;
}

fn uint fnv32_slice(char* s, usz len) @inline {
    uint h = 2166136261u;
    for (usz i = 0; i < len; i++) {
        h ^= (uint)s[i];
        h *= 16777619u;
    }
    return h;
}

fn bool parse_uint_dec(char* s, usz len, usz* pos, uint* out) {
    usz p = *pos;
    if (p >= len || s[p] < '0' || s[p] > '9') return false;
    uint v = 0;
    while (p < len && s[p] >= '0' && s[p] <= '9') {
        v = v * 10u + (uint)(s[p] - '0');
        p++;
    }
    *pos = p;
    *out = v;
    return true;
}

fn uint parse_octal(char* s, usz len) {
    uint v = 0;
    for (usz i = 0; i < len; i++) {
        char c = s[i];
        if (c < '0' || c > '7') break;
        v = (v << 3) | (uint)(c - '0');
    }
    return v;
}

fn uint parse_hex8(char* s, usz len) {
    uint v = 0;
    usz lim = len < 8 ? len : 8;
    for (usz i = 0; i < lim; i++) {
        char c = s[i];
        uint d = 0;
        if (c >= '0' && c <= '9') { d = (uint)(c - '0'); }
        else if (c >= 'a' && c <= 'f') { d = (uint)(c - 'a' + 10); }
        else if (c >= 'A' && c <= 'F') { d = (uint)(c - 'A' + 10); }
        else { break; }
        v = (v << 4) | d;
    }
    return v;
}

// Parses `@@ -a[,b] +c[,d] @@[ section]`
fn bool parse_hunk_header(char* line, usz len, Hunk* h) {
    if (!starts_with(line, len, "@@ -", 4)) return false;
    usz pos = 4;
    uint old_s = 0;
    uint old_c = 1;
    uint new_s = 0;
    uint new_c = 1;

    if (!parse_uint_dec(line, len, &pos, &old_s)) return false;
    if (pos < len && line[pos] == ',') {
        pos++;
        if (!parse_uint_dec(line, len, &pos, &old_c)) return false;
    }
    if (pos + 2 > len || line[pos] != ' ' || line[pos + 1] != '+') return false;
    pos += 2;
    if (!parse_uint_dec(line, len, &pos, &new_s)) return false;
    if (pos < len && line[pos] == ',') {
        pos++;
        if (!parse_uint_dec(line, len, &pos, &new_c)) return false;
    }
    if (pos + 3 > len || line[pos] != ' ' || line[pos + 1] != '@' || line[pos + 2] != '@') {
        return false;
    }
    pos += 3;
    while (pos < len && line[pos] == ' ') pos++;

    h.old_start = old_s;
    h.old_count = old_c;
    h.new_start = new_s;
    h.new_count = new_c;
    h.ctx_header = (pos < len) ? intern_slice(line + pos, len - pos) : { 0, 0 };
    return true;
}

fn void parse_diff_git_paths(char* line, usz len, FileDiff* fd) {
    // Format: `diff --git a/<old> b/<new>` or quoted `"a/<old>" "b/<new>"`
    usz p = 11; // skip "diff --git "
    while (p < len && line[p] == ' ') p++;
    if (p < len && line[p] == '"') {
        p++;
        if (p + 2 <= len && line[p] == 'a' && line[p + 1] == '/') p += 2;
        usz start = p;
        while (p < len && line[p] != '"') p++;
        fd.old_path = intern_slice(line + start, p - start);
        if (p < len) p++;
        while (p < len && line[p] == ' ') p++;
        if (p < len && line[p] == '"') p++;
        if (p + 2 <= len && line[p] == 'b' && line[p + 1] == '/') p += 2;
        start = p;
        while (p < len && line[p] != '"') p++;
        fd.new_path = intern_slice(line + start, p - start);
        return;
    }

    if (p + 2 <= len && line[p] == 'a' && line[p + 1] == '/') p += 2;
    usz s1 = p;
    // Find " b/" separator
    while (p + 3 <= len) {
        if (line[p] == ' ' && line[p + 1] == 'b' && line[p + 2] == '/') break;
        p++;
    }
    fd.old_path = intern_slice(line + s1, p - s1);
    if (p + 3 <= len) {
        p += 3;
        fd.new_path = intern_slice(line + p, len - p);
    }
}

// Parse complete unified git diff stream. Returns number of files parsed, or -1 on malformed hunk.
fn int parse_git_diff(char* src, usz src_len) {
    ast_reset();

    usz pos = 0;
    FileDiff* cur_file = null;
    Hunk* cur_hunk = null;
    uint cur_old_ln = 0;
    uint cur_new_ln = 0;
    ichar last_op = OP_CONTEXT;

    while (pos < src_len) {
        usz line_start = pos;
        while (pos < src_len && src[pos] != '\n') pos++;
        usz line_len = pos - line_start;
        if (line_len > 0 && src[line_start + line_len - 1] == '\r') {
            line_len--;
        }
        if (pos < src_len && src[pos] == '\n') pos++;
        char* line = src + line_start;

        if (starts_with(line, line_len, "diff --git ", 11)) {
            if (cur_hunk != null) {
                if (cur_hunk.dels + cur_hunk.ctxs != cur_hunk.old_count ||
                    cur_hunk.adds + cur_hunk.ctxs != cur_hunk.new_count) {
                    return -1;
                }
                cur_hunk = null;
            }
            if (g_ast.file_count >= MAX_FILES) return -2;
            cur_file = &g_ast.files[g_ast.file_count++];
            mem::memset(cur_file, 0, FileDiff::size);
            cur_file.kind = KIND_MODIFIED;
            cur_file.similarity = -1;
            cur_file.hunk_start = g_ast.hunk_count;
            parse_diff_git_paths(line, line_len, cur_file);
            continue;
        }

        if (cur_file == null) continue;

        if (cur_hunk != null) {
            // Check if hunk completed
            bool old_done = (cur_hunk.dels + cur_hunk.ctxs >= cur_hunk.old_count);
            bool new_done = (cur_hunk.adds + cur_hunk.ctxs >= cur_hunk.new_count);
            if (starts_with(line, line_len, "\\ No newline at end of file", 27)) {
                if (last_op == OP_DEL) { cur_file.no_eol_old = true; }
                else if (last_op == OP_ADD) { cur_file.no_eol_new = true; }
                else {
                    cur_file.no_eol_old = true;
                    cur_file.no_eol_new = true;
                }
                continue;
            }
            if (!(old_done && new_done)) {
                char c0 = (line_len > 0) ? line[0] : ' ';
                char* payload = (line_len > 0) ? (line + 1) : line;
                usz plen = (line_len > 0) ? (line_len - 1) : 0;
                if (c0 == '+' || c0 == '-' || c0 == ' ') {
                    if (g_ast.line_count >= MAX_LINES) return -2;
                    DiffLine* dl = &g_ast.lines[g_ast.line_count++];
                    if (c0 == '+') {
                        dl.op = OP_ADD;
                        dl.old_line = 0;
                        dl.new_line = cur_new_ln++;
                        cur_hunk.adds++;
                        cur_file.total_adds++;
                    } else if (c0 == '-') {
                        dl.op = OP_DEL;
                        dl.old_line = cur_old_ln++;
                        dl.new_line = 0;
                        cur_hunk.dels++;
                        cur_file.total_dels++;
                    } else {
                        dl.op = OP_CONTEXT;
                        dl.old_line = cur_old_ln++;
                        dl.new_line = cur_new_ln++;
                        cur_hunk.ctxs++;
                    }
                    dl.text_len = (uint)plen;
                    dl.hash32 = fnv32_slice(payload, plen);
                    cur_hunk.line_count++;
                    last_op = dl.op;
                    continue;
                } else {
                    return -1;
                }
            } else {
                if (cur_hunk.dels + cur_hunk.ctxs != cur_hunk.old_count ||
                    cur_hunk.adds + cur_hunk.ctxs != cur_hunk.new_count) {
                    return -1;
                }
                cur_hunk = null;
            }
        }

        if (starts_with(line, line_len, "@@ -", 4)) {
            if (g_ast.hunk_count >= MAX_HUNKS) return -2;
            cur_hunk = &g_ast.hunks[g_ast.hunk_count++];
            mem::memset(cur_hunk, 0, Hunk::size);
            if (!parse_hunk_header(line, line_len, cur_hunk)) return -1;
            cur_hunk.line_start = g_ast.line_count;
            cur_file.hunk_count++;
            cur_old_ln = cur_hunk.old_start;
            cur_new_ln = cur_hunk.new_start;
            last_op = OP_CONTEXT;
            continue;
        }

        if (starts_with(line, line_len, "old mode ", 9)) {
            cur_file.old_mode = parse_octal(line + 9, line_len - 9);
            if (cur_file.hunk_count == 0) cur_file.kind = KIND_MODE_ONLY;
        } else if (starts_with(line, line_len, "new mode ", 9)) {
            cur_file.new_mode = parse_octal(line + 9, line_len - 9);
        } else if (starts_with(line, line_len, "new file mode ", 14)) {
            cur_file.kind = KIND_ADDED;
            cur_file.new_mode = parse_octal(line + 14, line_len - 14);
        } else if (starts_with(line, line_len, "deleted file mode ", 18)) {
            cur_file.kind = KIND_DELETED;
            cur_file.old_mode = parse_octal(line + 18, line_len - 18);
        } else if (starts_with(line, line_len, "similarity index ", 17)) {
            usz p = 17;
            uint sim = 0;
            if (parse_uint_dec(line, line_len, &p, &sim)) {
                cur_file.similarity = (short)sim;
            }
        } else if (starts_with(line, line_len, "rename from ", 12)) {
            cur_file.kind = KIND_RENAMED;
            cur_file.old_path = intern_slice(line + 12, line_len - 12);
        } else if (starts_with(line, line_len, "rename to ", 10)) {
            cur_file.kind = KIND_RENAMED;
            cur_file.new_path = intern_slice(line + 10, line_len - 10);
        } else if (starts_with(line, line_len, "copy from ", 10)) {
            cur_file.kind = KIND_COPIED;
            cur_file.old_path = intern_slice(line + 10, line_len - 10);
        } else if (starts_with(line, line_len, "copy to ", 8)) {
            cur_file.kind = KIND_COPIED;
            cur_file.new_path = intern_slice(line + 8, line_len - 8);
        } else if (starts_with(line, line_len, "index ", 6)) {
            usz p = 6;
            cur_file.old_sha_prefix = parse_hex8(line + p, line_len - p);
            while (p + 1 < line_len && !(line[p] == '.' && line[p + 1] == '.')) p++;
            if (p + 2 <= line_len) {
                p += 2;
                cur_file.new_sha_prefix = parse_hex8(line + p, line_len - p);
                while (p < line_len && line[p] != ' ') p++;
                if (p + 1 < line_len) {
                    uint m = parse_octal(line + p + 1, line_len - (p + 1));
                    if (cur_file.old_mode == 0) cur_file.old_mode = m;
                    if (cur_file.new_mode == 0) cur_file.new_mode = m;
                }
            }
        } else if (starts_with(line, line_len, "Binary files ", 13)) {
            cur_file.is_binary = true;
        } else if (starts_with(line, line_len, "GIT binary patch", 16)) {
            cur_file.is_binary = true;
        } else if (cur_file.is_binary && starts_with(line, line_len, "literal ", 8)) {
            usz p = 8;
            uint bsz = 0;
            if (parse_uint_dec(line, line_len, &p, &bsz)) {
                cur_file.binary_bytes += bsz;
            }
        }
    }

    if (cur_hunk != null) {
        if (cur_hunk.dels + cur_hunk.ctxs != cur_hunk.old_count ||
            cur_hunk.adds + cur_hunk.ctxs != cur_hunk.new_count) {
            return -1;
        }
    }

    return (int)g_ast.file_count;
}
