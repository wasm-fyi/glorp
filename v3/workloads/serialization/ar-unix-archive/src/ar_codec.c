#include "ar_codec.h"
#include "glorp_shim.h"
#include <string.h>

typedef struct {
    uint8_t *data;
    size_t len;
    size_t cap;
} ar_buf_t;

static void buf_init(ar_buf_t *b, size_t cap) {
    b->data = (uint8_t *)glorp_malloc(cap);
    b->len = 0;
    b->cap = cap;
}

static void buf_reserve(ar_buf_t *b, size_t add) {
    if (b->len + add <= b->cap) return;
    size_t ncap = b->cap * 2;
    while (ncap < b->len + add) ncap *= 2;
    b->data = (uint8_t *)glorp_realloc(b->data, ncap);
    b->cap = ncap;
}

static void buf_push(ar_buf_t *b, const void *src, size_t n) {
    buf_reserve(b, n);
    memcpy(b->data + b->len, src, n);
    b->len += n;
}

static void buf_push_byte(ar_buf_t *b, uint8_t c) {
    buf_reserve(b, 1);
    b->data[b->len++] = c;
}

static void write_dec_field(char *dst, size_t width, uint64_t val) {
    char tmp[24];
    size_t n = 0;
    if (val == 0) {
        tmp[n++] = '0';
    } else {
        while (val > 0 && n < sizeof(tmp)) {
            tmp[n++] = (char)('0' + (val % 10u));
            val /= 10u;
        }
    }
    memset(dst, ' ', width);
    size_t copy_n = n < width ? n : width;
    for (size_t i = 0; i < copy_n; i++) {
        dst[i] = tmp[n - 1 - i];
    }
}

static void write_oct_field(char *dst, size_t width, uint32_t val) {
    char tmp[16];
    size_t n = 0;
    if (val == 0) {
        tmp[n++] = '0';
    } else {
        while (val > 0 && n < sizeof(tmp)) {
            tmp[n++] = (char)('0' + (val & 7u));
            val >>= 3;
        }
    }
    memset(dst, ' ', width);
    size_t copy_n = n < width ? n : width;
    for (size_t i = 0; i < copy_n; i++) {
        dst[i] = tmp[n - 1 - i];
    }
}

static void write_ar_header(
    uint8_t *hdr,
    const char *name,
    size_t name_len,
    uint32_t mtime,
    uint32_t uid,
    uint32_t gid,
    uint32_t mode,
    uint64_t size
) {
    memset(hdr, ' ', AR_HDR_LEN);
    size_t cpy = name_len < 16u ? name_len : 16u;
    memcpy(hdr, name, cpy);
    write_dec_field((char *)(hdr + 16), 12u, (uint64_t)mtime);
    write_dec_field((char *)(hdr + 28), 6u, (uint64_t)uid);
    write_dec_field((char *)(hdr + 34), 6u, (uint64_t)gid);
    write_oct_field((char *)(hdr + 40), 8u, mode);
    write_dec_field((char *)(hdr + 48), 10u, size);
    hdr[58] = 0x60;
    hdr[59] = '\n';
}

static uint64_t parse_dec_field(const uint8_t *p, size_t width, bool *ok) {
    uint64_t val = 0;
    bool seen = false;
    for (size_t i = 0; i < width; i++) {
        uint8_t c = p[i];
        if (c == ' ') {
            if (seen) break;
            continue;
        }
        if (c < '0' || c > '9') {
            *ok = false;
            return 0;
        }
        seen = true;
        val = val * 10u + (uint64_t)(c - '0');
    }
    *ok = seen;
    return val;
}

static uint32_t parse_oct_field(const uint8_t *p, size_t width, bool *ok) {
    uint32_t val = 0;
    bool seen = false;
    for (size_t i = 0; i < width; i++) {
        uint8_t c = p[i];
        if (c == ' ') {
            if (seen) break;
            continue;
        }
        if (c < '0' || c > '7') {
            *ok = false;
            return 0;
        }
        seen = true;
        val = (val << 3) | (uint32_t)(c - '0');
    }
    *ok = seen;
    return val;
}

static bool has_space(const char *s, size_t n) {
    for (size_t i = 0; i < n; i++) {
        if (s[i] == ' ') return true;
    }
    return false;
}

static void write_be32(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)((v >> 24) & 0xffu);
    p[1] = (uint8_t)((v >> 16) & 0xffu);
    p[2] = (uint8_t)((v >> 8) & 0xffu);
    p[3] = (uint8_t)(v & 0xffu);
}

static uint32_t read_be32(const uint8_t *p) {
    return ((uint32_t)p[0] << 24) |
           ((uint32_t)p[1] << 16) |
           ((uint32_t)p[2] << 8) |
           (uint32_t)p[3];
}

int ar_encode_archive(
    ar_format_t fmt,
    const ar_member_input_t *inputs,
    size_t count,
    bool emit_symtab,
    uint8_t **out_buf,
    size_t *out_len
) {
    if ((size_t)ar_header_stride() != AR_HDR_LEN) return -1;

    ar_buf_t gnu_strtab;
    buf_init(&gnu_strtab, 256);
    size_t *gnu_name_off = (size_t *)glorp_calloc(count + 1, sizeof(size_t));

    if (fmt == AR_FMT_GNU) {
        for (size_t i = 0; i < count; i++) {
            if (inputs[i].name_len > 15u) {
                gnu_name_off[i] = gnu_strtab.len;
                buf_push(&gnu_strtab, inputs[i].name, inputs[i].name_len);
                buf_push(&gnu_strtab, "/\n", 2);
            } else {
                gnu_name_off[i] = (size_t)-1;
            }
        }
    }

    ar_buf_t body;
    buf_init(&body, 4096);
    size_t *member_hdr_rel = (size_t *)glorp_calloc(count + 1, sizeof(size_t));

    for (size_t i = 0; i < count; i++) {
        const ar_member_input_t *m = &inputs[i];
        member_hdr_rel[i] = body.len;
        uint8_t hdr[AR_HDR_LEN];
        char name_field[20];
        memset(name_field, ' ', sizeof(name_field));

        if (fmt == AR_FMT_GNU) {
            if (gnu_name_off[i] != (size_t)-1) {
                name_field[0] = '/';
                write_dec_field(name_field + 1, 15u, (uint64_t)gnu_name_off[i]);
            } else {
                memcpy(name_field, m->name, m->name_len);
                name_field[m->name_len] = '/';
            }
            write_ar_header(hdr, name_field, 16u, m->mtime, m->uid, m->gid, m->mode, (uint64_t)m->size);
            buf_push(&body, hdr, AR_HDR_LEN);
            buf_push(&body, m->data, m->size);
            if ((m->size & 1u) != 0u) buf_push_byte(&body, '\n');
        } else {
            bool long_bsd = (m->name_len > 16u) || has_space(m->name, m->name_len);
            if (long_bsd) {
                size_t padded_nlen = (m->name_len + 3u) & ~3u;
                name_field[0] = '#';
                name_field[1] = '1';
                name_field[2] = '/';
                write_dec_field(name_field + 3, 13u, (uint64_t)padded_nlen);
                write_ar_header(hdr, name_field, 16u, m->mtime, m->uid, m->gid, m->mode,
                                (uint64_t)(padded_nlen + m->size));
                buf_push(&body, hdr, AR_HDR_LEN);
                buf_push(&body, m->name, m->name_len);
                for (size_t p = m->name_len; p < padded_nlen; p++) buf_push_byte(&body, 0);
                buf_push(&body, m->data, m->size);
                if (((padded_nlen + m->size) & 1u) != 0u) buf_push_byte(&body, '\n');
            } else {
                memcpy(name_field, m->name, m->name_len);
                write_ar_header(hdr, name_field, 16u, m->mtime, m->uid, m->gid, m->mode, (uint64_t)m->size);
                buf_push(&body, hdr, AR_HDR_LEN);
                buf_push(&body, m->data, m->size);
                if ((m->size & 1u) != 0u) buf_push_byte(&body, '\n');
            }
        }
    }

    /* Count symbols for GNU / table */
    size_t sym_cnt = 0;
    size_t sym_str_bytes = 0;
    if (emit_symtab && fmt == AR_FMT_GNU) {
        for (size_t i = 0; i < count; i++) {
            if (inputs[i].sym_name != NULL) {
                sym_cnt++;
                sym_str_bytes += strlen(inputs[i].sym_name) + 1u;
            }
        }
    }

    ar_buf_t out;
    buf_init(&out, 4096 + body.len);
    buf_push(&out, AR_MAGIC, AR_MAGIC_LEN);

    size_t pre_size = AR_MAGIC_LEN;
    size_t symtab_payload_len = 0;
    if (sym_cnt > 0) {
        symtab_payload_len = 4u + sym_cnt * 4u + sym_str_bytes;
        pre_size += AR_HDR_LEN + symtab_payload_len + (symtab_payload_len & 1u);
    }
    if (fmt == AR_FMT_GNU && gnu_strtab.len > 0) {
        pre_size += AR_HDR_LEN + gnu_strtab.len + (gnu_strtab.len & 1u);
    }

    if (sym_cnt > 0) {
        uint8_t shdr[AR_HDR_LEN];
        write_ar_header(shdr, "/", 1u, 0u, 0u, 0u, 0u, (uint64_t)symtab_payload_len);
        buf_push(&out, shdr, AR_HDR_LEN);
        uint8_t cnt_be[4];
        write_be32(cnt_be, (uint32_t)sym_cnt);
        buf_push(&out, cnt_be, 4u);
        for (size_t i = 0; i < count; i++) {
            if (inputs[i].sym_name != NULL) {
                uint8_t off_be[4];
                write_be32(off_be, (uint32_t)(pre_size + member_hdr_rel[i]));
                buf_push(&out, off_be, 4u);
            }
        }
        for (size_t i = 0; i < count; i++) {
            if (inputs[i].sym_name != NULL) {
                buf_push(&out, inputs[i].sym_name, strlen(inputs[i].sym_name) + 1u);
            }
        }
        if ((symtab_payload_len & 1u) != 0u) buf_push_byte(&out, '\n');
    }

    if (fmt == AR_FMT_GNU && gnu_strtab.len > 0) {
        uint8_t thdr[AR_HDR_LEN];
        write_ar_header(thdr, "//", 2u, 0u, 0u, 0u, 0u, (uint64_t)gnu_strtab.len);
        buf_push(&out, thdr, AR_HDR_LEN);
        buf_push(&out, gnu_strtab.data, gnu_strtab.len);
        if ((gnu_strtab.len & 1u) != 0u) buf_push_byte(&out, '\n');
    }

    buf_push(&out, body.data, body.len);
    *out_buf = out.data;
    *out_len = out.len;
    return 0;
}

int ar_decode_archive(
    const uint8_t *buf,
    size_t len,
    ar_archive_view_t *out_view
) {
    memset(out_view, 0, sizeof(*out_view));
    if (len < AR_MAGIC_LEN || memcmp(buf, AR_MAGIC, AR_MAGIC_LEN) != 0) {
        return -1;
    }

    size_t pos = AR_MAGIC_LEN;
    const char *gnu_strtab = NULL;
    size_t gnu_strtab_len = 0;

    size_t cap = 16;
    ar_member_view_t *members = (ar_member_view_t *)glorp_malloc(cap * sizeof(ar_member_view_t));
    size_t mcnt = 0;

    while (pos < len) {
        if (pos + AR_HDR_LEN > len) return -2;
        const uint8_t *hdr = buf + pos;
        if (hdr[58] != 0x60 || hdr[59] != '\n') return -3;

        bool ok = false;
        uint32_t mtime = (uint32_t)parse_dec_field(hdr + 16, 12u, &ok);
        if (!ok) mtime = 0;
        uint32_t uid = (uint32_t)parse_dec_field(hdr + 28, 6u, &ok);
        if (!ok) uid = 0;
        uint32_t gid = (uint32_t)parse_dec_field(hdr + 34, 6u, &ok);
        if (!ok) gid = 0;
        uint32_t mode = parse_oct_field(hdr + 40, 8u, &ok);
        if (!ok) mode = 0;
        uint64_t msize = parse_dec_field(hdr + 48, 10u, &ok);
        if (!ok) return -4;

        size_t payload_off = pos + AR_HDR_LEN;
        if (payload_off + msize > len) return -5;

        const uint8_t *payload = buf + payload_off;
        size_t next_pos = payload_off + (size_t)msize + ((size_t)msize & 1u);

        /* GNU symbol table `/` */
        if (hdr[0] == '/' && hdr[1] == ' ') {
            if (msize >= 4u) {
                uint32_t nsyms = read_be32(payload);
                if (4u + (size_t)nsyms * 4u <= msize) {
                    out_view->sym_count = nsyms;
                    out_view->sym_offsets = (uint32_t *)glorp_malloc(nsyms * sizeof(uint32_t));
                    for (uint32_t s = 0; s < nsyms; s++) {
                        out_view->sym_offsets[s] = read_be32(payload + 4u + s * 4u);
                    }
                    out_view->sym_names = (const char *)(payload + 4u + (size_t)nsyms * 4u);
                }
            }
            pos = next_pos;
            continue;
        }

        /* GNU long filename table `//` */
        if (hdr[0] == '/' && hdr[1] == '/' && hdr[2] == ' ') {
            gnu_strtab = (const char *)payload;
            gnu_strtab_len = (size_t)msize;
            pos = next_pos;
            continue;
        }

        char *resolved_name = NULL;
        size_t resolved_len = 0;
        const uint8_t *actual_data = payload;
        size_t actual_size = (size_t)msize;

        if (hdr[0] == '/' && hdr[1] >= '0' && hdr[1] <= '9') {
            bool ok_off = false;
            size_t str_off = (size_t)parse_dec_field(hdr + 1, 15u, &ok_off);
            if (!ok_off || gnu_strtab == NULL || str_off >= gnu_strtab_len) return -6;
            size_t e = str_off;
            while (e < gnu_strtab_len && gnu_strtab[e] != '\n' && gnu_strtab[e] != '/') e++;
            resolved_len = e - str_off;
            resolved_name = (char *)glorp_malloc(resolved_len + 1u);
            memcpy(resolved_name, gnu_strtab + str_off, resolved_len);
            resolved_name[resolved_len] = '\0';
        } else if (hdr[0] == '#' && hdr[1] == '1' && hdr[2] == '/') {
            bool ok_nlen = false;
            size_t bsd_nlen = (size_t)parse_dec_field(hdr + 3, 13u, &ok_nlen);
            if (!ok_nlen || bsd_nlen > actual_size) return -7;
            size_t actual_nlen = bsd_nlen;
            while (actual_nlen > 0 && payload[actual_nlen - 1] == '\0') actual_nlen--;
            resolved_len = actual_nlen;
            resolved_name = (char *)glorp_malloc(resolved_len + 1u);
            memcpy(resolved_name, payload, resolved_len);
            resolved_name[resolved_len] = '\0';
            actual_data = payload + bsd_nlen;
            actual_size -= bsd_nlen;
        } else {
            size_t end_n = 16u;
            while (end_n > 0 && hdr[end_n - 1] == ' ') end_n--;
            if (end_n > 0 && hdr[end_n - 1] == '/') end_n--;
            resolved_len = end_n;
            resolved_name = (char *)glorp_malloc(resolved_len + 1u);
            memcpy(resolved_name, hdr, resolved_len);
            resolved_name[resolved_len] = '\0';
        }

        if (mcnt == cap) {
            cap *= 2;
            members = (ar_member_view_t *)glorp_realloc(members, cap * sizeof(ar_member_view_t));
        }
        members[mcnt].name = resolved_name;
        members[mcnt].name_len = resolved_len;
        members[mcnt].mtime = mtime;
        members[mcnt].uid = uid;
        members[mcnt].gid = gid;
        members[mcnt].mode = mode;
        members[mcnt].data = actual_data;
        members[mcnt].size = actual_size;
        members[mcnt].hdr_offset = pos;
        mcnt++;

        pos = next_pos;
    }

    out_view->members = members;
    out_view->member_count = mcnt;
    return 0;
}
