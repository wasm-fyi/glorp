#include "syslog_scan.h"
#include "glorp_shim.h"
#include <string.h>

#define LIKELY(x)   __builtin_expect(!!(x), 1)
#define UNLIKELY(x) __builtin_expect(!!(x), 0)

typedef struct {
    const char *cur;
    const char *end;
    syslog_msg_t *msg;
} scan_ctx_t;

static int scan_pri(scan_ctx_t *ctx);
static int scan_timestamp(scan_ctx_t *ctx);
static int scan_header_fields(scan_ctx_t *ctx);
static int scan_sd(scan_ctx_t *ctx);

static bool read_token_sp(const char **p, const char *end, syslog_slice_t *out) {
    const char *s = *p;
    const char *start = s;
    while (LIKELY(s < end && *s != ' ')) {
        s++;
    }
    if (UNLIKELY(s == start)) return false;
    out->ptr = start;
    out->len = (size_t)(s - start);
    if (LIKELY(s < end && *s == ' ')) s++;
    *p = s;
    return true;
}

static bool valid_iso8601_ts(const char *p, size_t len) {
    if (len == 1 && p[0] == '-') return true;
    if (UNLIKELY(len < 20)) return false;
    if (UNLIKELY(p[4] != '-' || p[7] != '-' || p[10] != 'T' || p[13] != ':' || p[16] != ':')) {
        return false;
    }
    for (size_t i = 0; i < 19; i++) {
        if (i == 4 || i == 7 || i == 10 || i == 13 || i == 16) continue;
        if (UNLIKELY(p[i] < '0' || p[i] > '9')) return false;
    }
    size_t pos = 19;
    if (pos < len && p[pos] == '.') {
        pos++;
        if (UNLIKELY(pos >= len || p[pos] < '0' || p[pos] > '9')) return false;
        while (pos < len && p[pos] >= '0' && p[pos] <= '9') pos++;
    }
    if (UNLIKELY(pos >= len)) return false;
    if (p[pos] == 'Z') return pos + 1 == len;
    if ((p[pos] == '+' || p[pos] == '-') && pos + 6 == len && p[pos + 3] == ':') {
        return true;
    }
    return false;
}

static int scan_pri(scan_ctx_t *ctx) {
    const char *p = ctx->cur;
    const char *end = ctx->end;
    if (UNLIKELY(p >= end || *p != '<')) {
        return syslog_exn_guard(1, 1, 0);
    }
    p++;
    uint32_t pri = 0;
    size_t digits = 0;
    while (LIKELY(p < end && *p >= '0' && *p <= '9')) {
        pri = pri * 10u + (uint32_t)(*p - '0');
        p++;
        digits++;
        if (UNLIKELY(digits > 3)) return syslog_exn_guard(1, 2, (int32_t)pri);
    }
    if (UNLIKELY(digits == 0 || p >= end || *p != '>' || pri > 191u)) {
        return syslog_exn_guard(1, 3, (int32_t)pri);
    }
    p++;
    ctx->msg->facility = (uint8_t)(pri >> 3);
    ctx->msg->severity = (uint8_t)(pri & 7u);

    /* VERSION */
    if (UNLIKELY(p >= end || *p != '1')) {
        return syslog_exn_guard(2, (int32_t)(p < end ? *p : 0), 0);
    }
    p++;
    if (UNLIKELY(p >= end || *p != ' ')) {
        return syslog_exn_guard(2, 32, 0);
    }
    p++;
    ctx->msg->version = 1;
    ctx->cur = p;
    __attribute__((musttail)) return scan_timestamp(ctx);
}

static int scan_timestamp(scan_ctx_t *ctx) {
    const char *p = ctx->cur;
    if (UNLIKELY(!read_token_sp(&p, ctx->end, &ctx->msg->timestamp))) {
        return syslog_exn_guard(3, 1, 0);
    }
    if (UNLIKELY(!valid_iso8601_ts(ctx->msg->timestamp.ptr, ctx->msg->timestamp.len))) {
        return syslog_exn_guard(3, (int32_t)ctx->msg->timestamp.len, 0);
    }
    ctx->cur = p;
    __attribute__((musttail)) return scan_header_fields(ctx);
}

static int scan_header_fields(scan_ctx_t *ctx) {
    const char *p = ctx->cur;
    const char *end = ctx->end;
    if (UNLIKELY(!read_token_sp(&p, end, &ctx->msg->hostname))) return syslog_exn_guard(3, 10, 0);
    if (UNLIKELY(!read_token_sp(&p, end, &ctx->msg->app_name))) return syslog_exn_guard(3, 11, 0);
    if (UNLIKELY(!read_token_sp(&p, end, &ctx->msg->procid))) return syslog_exn_guard(3, 12, 0);
    if (UNLIKELY(!read_token_sp(&p, end, &ctx->msg->msgid))) return syslog_exn_guard(3, 13, 0);
    ctx->cur = p;
    __attribute__((musttail)) return scan_sd(ctx);
}

static int scan_sd(scan_ctx_t *ctx) {
    const char *p = ctx->cur;
    const char *end = ctx->end;
    if (UNLIKELY(p >= end)) return syslog_exn_guard(4, 0, 1);

    if (*p == '-') {
        p++;
        ctx->msg->sd_elems = NULL;
        ctx->msg->sd_count = 0;
        if (LIKELY(p < end && *p == ' ')) {
            p++;
            ctx->msg->msg.ptr = p;
            ctx->msg->msg.len = (size_t)(end - p);
        } else {
            ctx->msg->msg.ptr = p;
            ctx->msg->msg.len = 0;
        }
        return 0;
    }

    /* Validate balanced SD-ELEMENT brackets and escapes via Wasm tail-call/exn guard */
    int32_t guard_rc = syslog_exn_guard(0, (int32_t)(uintptr_t)p, (int32_t)(uintptr_t)end);
    if (UNLIKELY(guard_rc != 0)) {
        return guard_rc;
    }

    size_t elem_cap = 8;
    syslog_sd_elem_t *elems = (syslog_sd_elem_t *)glorp_malloc(elem_cap * sizeof(syslog_sd_elem_t));
    size_t elem_cnt = 0;

    while (p < end && *p == '[') {
        p++;
        const char *id_start = p;
        while (LIKELY(p < end && *p != ' ' && *p != ']')) p++;
        if (UNLIKELY(p == id_start || p >= end)) {
            return syslog_exn_guard(4, (int32_t)(uintptr_t)p, 2);
        }

        if (UNLIKELY(elem_cnt == elem_cap)) {
            elem_cap *= 2;
            elems = (syslog_sd_elem_t *)glorp_realloc(elems, elem_cap * sizeof(syslog_sd_elem_t));
        }

        syslog_sd_elem_t *el = &elems[elem_cnt++];
        el->sd_id.ptr = id_start;
        el->sd_id.len = (size_t)(p - id_start);

        size_t pcap = 8;
        el->params = (syslog_sd_param_t *)glorp_malloc(pcap * sizeof(syslog_sd_param_t));
        el->param_count = 0;

        while (p < end && *p == ' ') {
            p++;
            const char *kstart = p;
            while (LIKELY(p < end && *p != '=' && *p != ']' && *p != ' ')) p++;
            if (UNLIKELY(p == kstart || p >= end || *p != '=')) {
                return syslog_exn_guard(4, (int32_t)(uintptr_t)p, 3);
            }
            syslog_slice_t key = { kstart, (size_t)(p - kstart) };
            p++; /* '=' */
            if (UNLIKELY(p >= end || *p != '"')) {
                return syslog_exn_guard(4, (int32_t)(uintptr_t)p, 4);
            }
            p++; /* '"' */

            const char *vstart = p;
            size_t raw_cap = 64;
            char *ubuf = (char *)glorp_malloc(raw_cap);
            size_t ulen = 0;
            while (LIKELY(p < end && *p != '"')) {
                char ch = *p++;
                if (UNLIKELY(ch == '\\' && p < end)) {
                    char next = *p++;
                    if (next == '"' || next == '\\' || next == ']') {
                        ch = next;
                    } else {
                        if (UNLIKELY(ulen + 2 >= raw_cap)) {
                            raw_cap *= 2;
                            ubuf = (char *)glorp_realloc(ubuf, raw_cap);
                        }
                        ubuf[ulen++] = '\\';
                        ch = next;
                    }
                }
                if (UNLIKELY(ulen + 1 >= raw_cap)) {
                    raw_cap *= 2;
                    ubuf = (char *)glorp_realloc(ubuf, raw_cap);
                }
                ubuf[ulen++] = ch;
            }
            if (UNLIKELY(p >= end || *p != '"')) {
                return syslog_exn_guard(4, (int32_t)(uintptr_t)vstart, 5);
            }
            p++; /* closing '"' */
            ubuf[ulen] = '\0';

            if (UNLIKELY(el->param_count == pcap)) {
                pcap *= 2;
                el->params = (syslog_sd_param_t *)glorp_realloc(el->params, pcap * sizeof(syslog_sd_param_t));
            }
            el->params[el->param_count].key = key;
            el->params[el->param_count].unescaped_val = ubuf;
            el->params[el->param_count].val_len = ulen;
            el->param_count++;
        }

        if (UNLIKELY(p >= end || *p != ']')) {
            return syslog_exn_guard(4, (int32_t)(uintptr_t)p, 6);
        }
        p++; /* ']' */
    }

    ctx->msg->sd_elems = elems;
    ctx->msg->sd_count = elem_cnt;
    if (LIKELY(p < end && *p == ' ')) {
        p++;
        ctx->msg->msg.ptr = p;
        ctx->msg->msg.len = (size_t)(end - p);
    } else {
        ctx->msg->msg.ptr = p;
        ctx->msg->msg.len = 0;
    }
    return 0;
}

int syslog_parse_rfc5424(const char *buf, size_t len, syslog_msg_t *out) {
    memset(out, 0, sizeof(*out));
    scan_ctx_t ctx = { buf, buf + len, out };
    return scan_pri(&ctx);
}
