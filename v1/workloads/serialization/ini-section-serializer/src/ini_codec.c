#include "ini_codec.h"
#include "glorp_shim.h"
#include <stdlib.h>
#include <string.h>
#include <ctype.h>

static char *dup_str_n(const char *s, size_t n) {
    char *p = (char *)glorp_malloc(n + 1);
    if (!p) return NULL;
    if (n > 0) memcpy(p, s, n);
    p[n] = '\0';
    return p;
}

static char *dup_str(const char *s) {
    return s ? dup_str_n(s, strlen(s)) : NULL;
}

void ini_doc_init(IniDoc *doc) {
    doc->sections = NULL;
    doc->section_count = 0;
    doc->section_cap = 0;
}

static IniSection *find_or_add_section(IniDoc *doc, const char *name, const char *comment) {
    for (size_t i = 0; i < doc->section_count; i++) {
        if (strcmp(doc->sections[i].name, name) == 0) {
            if (comment && !doc->sections[i].comment) {
                doc->sections[i].comment = dup_str(comment);
            }
            return &doc->sections[i];
        }
    }
    if (doc->section_count == doc->section_cap) {
        size_t ncap = doc->section_cap == 0 ? 8 : doc->section_cap * 2;
        IniSection *ns = (IniSection *)glorp_realloc(doc->sections, ncap * sizeof(IniSection));
        if (!ns) return NULL;
        doc->sections = ns;
        doc->section_cap = ncap;
    }
    IniSection *sec = &doc->sections[doc->section_count];
    sec->name = dup_str(name);
    sec->comment = comment ? dup_str(comment) : NULL;
    sec->entries = NULL;
    sec->entry_count = 0;
    sec->entry_cap = 0;
    sec->order_idx = (uint32_t)doc->section_count;
    doc->section_count++;
    return sec;
}

bool ini_set(IniDoc *doc, const char *section, const char *key, const char *value,
             const char *comment, const char *inline_cmt) {
    IniSection *sec = find_or_add_section(doc, section ? section : "", NULL);
    if (!sec) return false;
    if (sec->entry_count == sec->entry_cap) {
        size_t ncap = sec->entry_cap == 0 ? 8 : sec->entry_cap * 2;
        IniEntry *ne = (IniEntry *)glorp_realloc(sec->entries, ncap * sizeof(IniEntry));
        if (!ne) return false;
        sec->entries = ne;
        sec->entry_cap = ncap;
    }
    IniEntry *e = &sec->entries[sec->entry_count];
    e->key = dup_str(key);
    e->value = dup_str(value);
    e->comment = comment ? dup_str(comment) : NULL;
    e->inline_cmt = inline_cmt ? dup_str(inline_cmt) : NULL;
    e->order_idx = (uint32_t)sec->entry_count;
    if (!e->key || !e->value) return false;
    sec->entry_count++;
    return true;
}

typedef struct StrBuf {
    char *data;
    size_t len;
    size_t cap;
    bool err;
} StrBuf;

static void sb_init(StrBuf *sb, size_t cap) {
    sb->data = (char *)glorp_malloc(cap);
    sb->len = 0;
    sb->cap = sb->data ? cap : 0;
    sb->err = (sb->data == NULL);
}

static void sb_push(StrBuf *sb, char c) {
    if (sb->err) return;
    if (sb->len + 1 >= sb->cap) {
        size_t ncap = sb->cap * 2;
        char *nd = (char *)glorp_realloc(sb->data, ncap);
        if (!nd) { sb->err = true; return; }
        sb->data = nd;
        sb->cap = ncap;
    }
    sb->data[sb->len++] = c;
    sb->data[sb->len] = '\0';
}

static void sb_append_n(StrBuf *sb, const char *s, size_t n) {
    for (size_t i = 0; i < n; i++) sb_push(sb, s[i]);
}

static int hex_val(char c) {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
}

static void unescape_value(const char *raw, size_t len, StrBuf *out, StrBuf *inline_cmt) {
    out->len = 0;
    if (out->data) out->data[0] = '\0';
    inline_cmt->len = 0;
    if (inline_cmt->data) inline_cmt->data[0] = '\0';

    /* Trim leading whitespace */
    size_t i = 0;
    while (i < len && (raw[i] == ' ' || raw[i] == '\t')) i++;
    if (i < len && raw[i] == '"') {
        /* Quoted string value */
        i++;
        while (i < len) {
            char c = raw[i++];
            if (c == '"') break;
            if (c == '\\' && i < len) {
                char esc = raw[i++];
                if (esc == 'n') sb_push(out, '\n');
                else if (esc == 'r') sb_push(out, '\r');
                else if (esc == 't') sb_push(out, '\t');
                else if (esc == '\\') sb_push(out, '\\');
                else if (esc == '"') sb_push(out, '"');
                else if (esc == 'x' && i + 1 < len) {
                    int h1 = hex_val(raw[i]);
                    int h2 = hex_val(raw[i + 1]);
                    if (h1 >= 0 && h2 >= 0) {
                        sb_push(out, (char)((h1 << 4) | h2));
                        i += 2;
                    } else {
                        sb_push(out, 'x');
                    }
                } else {
                    sb_push(out, esc);
                }
            } else {
                sb_push(out, c);
            }
        }
        while (i < len && (raw[i] == ' ' || raw[i] == '\t')) i++;
        if (i < len && (raw[i] == '#' || raw[i] == ';')) {
            sb_append_n(inline_cmt, raw + i, len - i);
        }
        return;
    }

    /* Unquoted value: handle inline comment starting after whitespace and backslash escapes */
    size_t end = len;
    while (end > i && (raw[end - 1] == ' ' || raw[end - 1] == '\t')) end--;
    for (size_t k = i; k < end; k++) {
        if (raw[k] == '\\' && k + 1 < end) {
            char esc = raw[++k];
            if (esc == 'n') sb_push(out, '\n');
            else if (esc == 't') sb_push(out, '\t');
            else if (esc == '\\') sb_push(out, '\\');
            else if (esc == '#' || esc == ';') sb_push(out, esc);
            else { sb_push(out, '\\'); sb_push(out, esc); }
            continue;
        }
        if ((raw[k] == '#' || raw[k] == ';') && k > i && (raw[k - 1] == ' ' || raw[k - 1] == '\t')) {
            /* Trim trailing space before inline comment */
            while (out->len > 0 && (out->data[out->len - 1] == ' ' || out->data[out->len - 1] == '\t')) {
                out->len--;
            }
            out->data[out->len] = '\0';
            sb_append_n(inline_cmt, raw + k, end - k);
            return;
        }
        sb_push(out, raw[k]);
    }
}

bool ini_parse(IniDoc *doc, const char *input, size_t len) {
    ini_doc_init(doc);
    StrBuf line_buf, cmt_buf, val_buf, icmt_buf;
    sb_init(&line_buf, 256);
    sb_init(&cmt_buf, 256);
    sb_init(&val_buf, 256);
    sb_init(&icmt_buf, 128);
    if (line_buf.err || cmt_buf.err || val_buf.err || icmt_buf.err) return false;

    const char *cur_sec = "";
    size_t pos = 0;

    while (pos < len) {
        /* Read logical line handling backslash EOL continuation */
        line_buf.len = 0;
        line_buf.data[0] = '\0';
        bool first_phys = true;
        while (pos < len) {
            size_t lstart = pos;
            while (pos < len && input[pos] != '\n') pos++;
            size_t lend = pos;
            if (pos < len && input[pos] == '\n') pos++;
            if (lend > lstart && input[lend - 1] == '\r') lend--;

            /* Trim leading spaces on continuation lines */
            if (!first_phys) {
                while (lstart < lend && (input[lstart] == ' ' || input[lstart] == '\t')) lstart++;
            }

            /* Check trailing unescaped backslash for multiline continuation */
            size_t bs = 0;
            size_t p = lend;
            while (p > lstart && input[p - 1] == '\\') { bs++; p--; }
            bool cont = (bs & 1u) != 0;
            if (cont) lend--;

            if (!first_phys) sb_push(&line_buf, ' ');
            sb_append_n(&line_buf, input + lstart, lend - lstart);
            first_phys = false;
            if (!cont) break;
        }
        if (line_buf.err) return false;

        const char *s = line_buf.data;
        size_t n = line_buf.len;
        size_t i = 0;
        while (i < n && (s[i] == ' ' || s[i] == '\t')) i++;
        if (i == n) continue;

        /* Comment line */
        if (s[i] == '#' || s[i] == ';') {
            if (cmt_buf.len > 0) sb_push(&cmt_buf, '\n');
            sb_append_n(&cmt_buf, s + i, n - i);
            continue;
        }

        /* Section header */
        if (s[i] == '[') {
            size_t rbr = i + 1;
            while (rbr < n && s[rbr] != ']') rbr++;
            if (rbr >= n) return false;
            size_t s0 = i + 1;
            size_t s1 = rbr;
            while (s0 < s1 && (s[s0] == ' ' || s[s0] == '\t')) s0++;
            while (s1 > s0 && (s[s1 - 1] == ' ' || s[s1 - 1] == '\t')) s1--;
            char *sec_name = dup_str_n(s + s0, s1 - s0);
            if (!sec_name) return false;
            IniSection *sec = find_or_add_section(doc, sec_name, cmt_buf.len > 0 ? cmt_buf.data : NULL);
            if (!sec) return false;
            cur_sec = sec->name;
            cmt_buf.len = 0;
            cmt_buf.data[0] = '\0';
            continue;
        }

        /* Key = Value */
        size_t eq = i;
        while (eq < n && s[eq] != '=') eq++;
        if (eq >= n) return false;
        size_t k1 = eq;
        while (k1 > i && (s[k1 - 1] == ' ' || s[k1 - 1] == '\t')) k1--;
        char *key = dup_str_n(s + i, k1 - i);
        if (!key) return false;

        unescape_value(s + eq + 1, n - (eq + 1), &val_buf, &icmt_buf);
        if (val_buf.err || icmt_buf.err) return false;

        if (!ini_set(doc, cur_sec, key, val_buf.data,
                     cmt_buf.len > 0 ? cmt_buf.data : NULL,
                     icmt_buf.len > 0 ? icmt_buf.data : NULL)) {
            return false;
        }
        cmt_buf.len = 0;
        cmt_buf.data[0] = '\0';
    }
    return true;
}

static int cmp_section_ptr(const void *a, const void *b) {
    const IniSection *sa = *(const IniSection *const *)a;
    const IniSection *sb = *(const IniSection *const *)b;
    if (sa->name[0] == '\0' && sb->name[0] != '\0') return -1;
    if (sb->name[0] == '\0' && sa->name[0] != '\0') return 1;
    int c = strcmp(sa->name, sb->name);
    if (c != 0) return c;
    return (sa->order_idx < sb->order_idx) ? -1 : (sa->order_idx > sb->order_idx ? 1 : 0);
}

static int cmp_entry_ptr(const void *a, const void *b) {
    const IniEntry *ea = *(const IniEntry *const *)a;
    const IniEntry *eb = *(const IniEntry *const *)b;
    int c = strcmp(ea->key, eb->key);
    if (c != 0) return c;
    return (ea->order_idx < eb->order_idx) ? -1 : (ea->order_idx > eb->order_idx ? 1 : 0);
}

typedef struct OutCursor {
    char *buf;
    size_t pos;
    size_t cap;
    bool err;
} OutCursor;

static void oc_putc(OutCursor *oc, char c) {
    if (oc->err || oc->pos >= oc->cap) { oc->err = true; return; }
    oc->buf[oc->pos++] = c;
}

static void oc_puts(OutCursor *oc, const char *s) {
    if (!s) return;
    while (*s) oc_putc(oc, *s++);
}

static bool needs_quoting(const char *v) {
    size_t n = strlen(v);
    if (n == 0) return false;
    if (v[0] == ' ' || v[0] == '\t' || v[n - 1] == ' ' || v[n - 1] == '\t') return true;
    for (size_t i = 0; i < n; i++) {
        unsigned char c = (unsigned char)v[i];
        if (c == '\n' || c == '\r' || c == '\t' || c == '"' || c == '\\' || c < 0x20 || c >= 0x7f) {
            return true;
        }
    }
    return false;
}

static void emit_value(OutCursor *oc, const char *v, const IniEmitOpts *opts) {
    static const char HEX[] = "0123456789abcdef";
    bool quote = needs_quoting(v);
    if (quote) {
        oc_putc(oc, '"');
        for (const char *p = v; *p; p++) {
            unsigned char c = (unsigned char)*p;
            if (c == '\\') oc_puts(oc, "\\\\");
            else if (c == '"') oc_puts(oc, "\\\"");
            else if (c == '\n') oc_puts(oc, "\\n");
            else if (c == '\r') oc_puts(oc, "\\r");
            else if (c == '\t') oc_puts(oc, "\\t");
            else if (c < 0x20 || c >= 0x7f) {
                oc_puts(oc, "\\x");
                oc_putc(oc, HEX[(c >> 4) & 0xf]);
                oc_putc(oc, HEX[c & 0xf]);
            } else {
                oc_putc(oc, (char)c);
            }
        }
        oc_putc(oc, '"');
        return;
    }

    size_t vlen = strlen(v);
    size_t col = 0;
    size_t wrap = opts->wrap_col > 16 ? opts->wrap_col : 64;
    for (size_t i = 0; i < vlen; i++) {
        char c = v[i];
        if (opts->wrap_multiline && col >= wrap && c == ' ' && i + 1 < vlen) {
            oc_puts(oc, " \\\n    ");
            col = 4;
            continue;
        }
        if (c == '#' || c == ';') {
            oc_putc(oc, '\\');
        }
        oc_putc(oc, c);
        col++;
    }
}

bool ini_serialize(const IniDoc *doc, const IniEmitOpts *opts, char *out, size_t cap, size_t *out_len) {
    OutCursor oc = { out, 0, cap, false };
    if (doc->section_count == 0) {
        if (cap > 0) out[0] = '\0';
        *out_len = 0;
        return cap > 0;
    }

    const IniSection **secs = (const IniSection **)glorp_malloc(doc->section_count * sizeof(IniSection *));
    if (!secs) return false;
    for (size_t i = 0; i < doc->section_count; i++) secs[i] = &doc->sections[i];
    if (opts->sort_sections && doc->section_count > 1) {
        qsort(secs, doc->section_count, sizeof(IniSection *), cmp_section_ptr);
    }

    for (size_t s = 0; s < doc->section_count; s++) {
        const IniSection *sec = secs[s];
        if (s > 0) oc_putc(&oc, '\n');
        if (sec->comment) {
            oc_puts(&oc, sec->comment);
            oc_putc(&oc, '\n');
        }
        if (sec->name[0] != '\0') {
            oc_putc(&oc, '[');
            oc_puts(&oc, sec->name);
            oc_puts(&oc, "]\n");
        }
        if (sec->entry_count == 0) continue;

        const IniEntry **ents = (const IniEntry **)glorp_malloc(sec->entry_count * sizeof(IniEntry *));
        if (!ents) return false;
        for (size_t i = 0; i < sec->entry_count; i++) ents[i] = &sec->entries[i];
        if (opts->sort_keys && sec->entry_count > 1) {
            qsort(ents, sec->entry_count, sizeof(IniEntry *), cmp_entry_ptr);
        }

        for (size_t i = 0; i < sec->entry_count; i++) {
            const IniEntry *e = ents[i];
            if (e->comment) {
                oc_puts(&oc, e->comment);
                oc_putc(&oc, '\n');
            }
            oc_puts(&oc, e->key);
            oc_puts(&oc, opts->systemd_style ? "=" : " = ");
            emit_value(&oc, e->value, opts);
            if (e->inline_cmt) {
                oc_putc(&oc, ' ');
                oc_puts(&oc, e->inline_cmt);
            }
            oc_putc(&oc, '\n');
        }
    }

    if (oc.err || oc.pos >= oc.cap) return false;
    oc.buf[oc.pos] = '\0';
    *out_len = oc.pos;
    return true;
}

static bool opt_str_eq(const char *a, const char *b) {
    if (!a && !b) return true;
    if (!a || !b) return false;
    return strcmp(a, b) == 0;
}

bool ini_docs_equal(const IniDoc *a, const IniDoc *b) {
    if (a->section_count != b->section_count) return false;
    for (size_t s = 0; s < a->section_count; s++) {
        const IniSection *sa = &a->sections[s];
        const IniSection *sb = &b->sections[s];
        if (strcmp(sa->name, sb->name) != 0) return false;
        if (!opt_str_eq(sa->comment, sb->comment)) return false;
        if (sa->entry_count != sb->entry_count) return false;
        for (size_t i = 0; i < sa->entry_count; i++) {
            const IniEntry *ea = &sa->entries[i];
            const IniEntry *eb = &sb->entries[i];
            if (strcmp(ea->key, eb->key) != 0) return false;
            if (strcmp(ea->value, eb->value) != 0) return false;
            if (!opt_str_eq(ea->comment, eb->comment)) return false;
            if (!opt_str_eq(ea->inline_cmt, eb->inline_cmt)) return false;
        }
    }
    return true;
}

uint64_t ini_hash_doc(uint64_t h, const IniDoc *doc) {
    h = glorp_fnv1a64_u64(h, (uint64_t)doc->section_count);
    for (size_t s = 0; s < doc->section_count; s++) {
        const IniSection *sec = &doc->sections[s];
        h = glorp_fnv1a64_bytes(h, sec->name, strlen(sec->name));
        h = glorp_fnv1a64_u64(h, (uint64_t)sec->entry_count);
        for (size_t i = 0; i < sec->entry_count; i++) {
            const IniEntry *e = &sec->entries[i];
            h = glorp_fnv1a64_bytes(h, e->key, strlen(e->key));
            h = glorp_fnv1a64_bytes(h, e->value, strlen(e->value));
        }
    }
    return h;
}
