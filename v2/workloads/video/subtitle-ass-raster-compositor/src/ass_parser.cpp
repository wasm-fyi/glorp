#include "ass_parser.hpp"
#include "glorp_shim.h"
#include <string.h>
#include <ctype.h>
#include <math.h>

namespace ass {

void Path::init(int32_t initial_cap) {
    cap = initial_cap > 0 ? initial_cap : 64;
    count = 0;
    segs = (PathSeg*)glorp_malloc((size_t)cap * sizeof(PathSeg));
}

void Path::clear() {
    count = 0;
}

static void path_ensure(Path* p) {
    if (p->count >= p->cap) {
        p->cap *= 2;
        p->segs = (PathSeg*)glorp_realloc(p->segs, (size_t)p->cap * sizeof(PathSeg));
    }
}

void Path::push_move(float x, float y) {
    path_ensure(this);
    segs[count++] = PathSeg{PathCmd::Move, x, y, 0, 0, 0, 0};
}

void Path::push_line(float x, float y) {
    path_ensure(this);
    segs[count++] = PathSeg{PathCmd::Line, x, y, 0, 0, 0, 0};
}

void Path::push_cubic(float cx1, float cy1, float cx2, float cy2, float x, float y) {
    path_ensure(this);
    segs[count++] = PathSeg{PathCmd::Cubic, cx1, cy1, cx2, cy2, x, y};
}

void Path::close() {
    path_ensure(this);
    segs[count++] = PathSeg{PathCmd::Close, 0, 0, 0, 0, 0, 0};
}

static int32_t hex_val(char c) {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return 0;
}

// Parse &HAABBGGRR or &HBBGGRR&
static Color parse_ass_color(const char* s, Color def) {
    while (*s == ' ' || *s == '&' || *s == 'H' || *s == 'h') s++;
    uint32_t val = 0;
    int digits = 0;
    while (*s && (isxdigit((unsigned char)*s)) && digits < 8) {
        val = (val << 4) | (uint32_t)hex_val(*s);
        s++;
        digits++;
    }
    if (digits == 0) return def;
    Color c;
    c.r = (uint8_t)(val & 0xFFu);
    c.g = (uint8_t)((val >> 8) & 0xFFu);
    c.b = (uint8_t)((val >> 16) & 0xFFu);
    if (digits > 6) {
        uint8_t ass_a = (uint8_t)((val >> 24) & 0xFFu);
        c.a = (uint8_t)(255u - ass_a);
    } else {
        c.a = def.a;
    }
    return c;
}

static uint8_t parse_ass_alpha(const char* s, uint8_t def_opacity) {
    while (*s == ' ' || *s == '&' || *s == 'H' || *s == 'h') s++;
    if (!isxdigit((unsigned char)*s)) return def_opacity;
    uint32_t v = (uint32_t)hex_val(s[0]);
    if (isxdigit((unsigned char)s[1])) {
        v = (v << 4) | (uint32_t)hex_val(s[1]);
    }
    return (uint8_t)(255u - (v & 0xFFu));
}

static float parse_float_span(const char*& p) {
    while (*p == ' ' || *p == '\t') p++;
    float sign = 1.0f;
    if (*p == '-') { sign = -1.0f; p++; }
    else if (*p == '+') { p++; }
    float v = 0.0f;
    while (*p >= '0' && *p <= '9') {
        v = v * 10.0f + (float)(*p - '0');
        p++;
    }
    if (*p == '.') {
        p++;
        float place = 0.1f;
        while (*p >= '0' && *p <= '9') {
            v += (float)(*p - '0') * place;
            place *= 0.1f;
            p++;
        }
    }
    return sign * v;
}

static int32_t parse_int_span(const char*& p) {
    while (*p == ' ' || *p == '\t') p++;
    int32_t sign = 1;
    if (*p == '-') { sign = -1; p++; }
    else if (*p == '+') { p++; }
    int32_t v = 0;
    while (*p >= '0' && *p <= '9') {
        v = v * 10 + (*p - '0');
        p++;
    }
    return sign * v;
}

// H:MM:SS.cc -> centiseconds
static int32_t parse_ass_time_cs(const char* s) {
    while (*s == ' ') s++;
    int32_t h = parse_int_span(s);
    if (*s == ':') s++;
    int32_t m = parse_int_span(s);
    if (*s == ':') s++;
    int32_t sec = parse_int_span(s);
    int32_t cs = 0;
    if (*s == '.' || *s == ':') {
        s++;
        int d0 = (*s >= '0' && *s <= '9') ? (*s++ - '0') : 0;
        int d1 = (*s >= '0' && *s <= '9') ? (*s++ - '0') : 0;
        cs = d0 * 10 + d1;
    }
    return ((h * 60 + m) * 60 + sec) * 100 + cs;
}

static void copy_trimmed(char* dst, size_t cap, const char* src, size_t len) {
    while (len > 0 && (*src == ' ' || *src == '\t')) { src++; len--; }
    while (len > 0 && (src[len - 1] == ' ' || src[len - 1] == '\t' || src[len - 1] == '\r')) { len--; }
    size_t n = len < cap - 1 ? len : cap - 1;
    memcpy(dst, src, n);
    dst[n] = '\0';
}

static int32_t split_csv(const char* line, const char** starts, int32_t* lens, int32_t max_fields) {
    int32_t count = 0;
    const char* p = line;
    while (count < max_fields - 1) {
        const char* comma = strchr(p, ',');
        if (!comma) break;
        starts[count] = p;
        lens[count] = (int32_t)(comma - p);
        count++;
        p = comma + 1;
    }
    starts[count] = p;
    lens[count] = (int32_t)strlen(p);
    count++;
    return count;
}

const Style* find_style(const Script* s, const char* name) {
    for (int32_t i = 0; i < s->style_count; i++) {
        if (strcmp(s->styles[i].name, name) == 0) return &s->styles[i];
    }
    return s->style_count > 0 ? &s->styles[0] : nullptr;
}

static void push_run(DialogueEvent* ev, const SyllableRun& r) {
    if (ev->run_count >= ev->run_cap) {
        ev->run_cap *= 2;
        ev->runs = (SyllableRun*)glorp_realloc(ev->runs, (size_t)ev->run_cap * sizeof(SyllableRun));
    }
    ev->runs[ev->run_count++] = r;
}

static void parse_dialogue_text(DialogueEvent* ev, const Style* st, const char* text) {
    SyllableRun cur;
    memset(&cur, 0, sizeof(cur));
    cur.start_cs = ev->start_cs;
    cur.dur_cs = ev->end_cs - ev->start_cs;
    cur.kara_mode = KaraMode::None;
    cur.primary = st->primary;
    cur.secondary = st->secondary;
    cur.outline = st->outline;
    cur.back = st->back;
    cur.border_w = st->border_w;
    cur.shadow_d = st->shadow_d;
    cur.blur_r = 0.0f;
    cur.scale_x = 1.0f;
    cur.scale_y = 1.0f;
    cur.rot_deg = 0.0f;
    cur.draw_mode = 0;

    int32_t kara_cursor_cs = ev->start_cs;
    const char* p = text;

    while (*p) {
        if (*p == '{') {
            if (cur.text_len > 0) {
                push_run(ev, cur);
                cur.text_len = 0;
                cur.text[0] = '\0';
                if (cur.kara_mode != KaraMode::None) {
                    cur.start_cs = kara_cursor_cs;
                    cur.kara_mode = KaraMode::None;
                }
            }
            p++; // skip '{'
            while (*p && *p != '}') {
                if (*p != '\\') { p++; continue; }
                p++; // skip '\'
                if (strncmp(p, "pos(", 4) == 0) {
                    p += 4;
                    ev->has_pos = true;
                    ev->pos_x = parse_float_span(p);
                    if (*p == ',') p++;
                    ev->pos_y = parse_float_span(p);
                    while (*p && *p != ')' && *p != '}') p++;
                    if (*p == ')') p++;
                } else if (strncmp(p, "move(", 5) == 0) {
                    p += 5;
                    ev->has_move = true;
                    ev->move_x1 = parse_float_span(p); if (*p == ',') p++;
                    ev->move_y1 = parse_float_span(p); if (*p == ',') p++;
                    ev->move_x2 = parse_float_span(p); if (*p == ',') p++;
                    ev->move_y2 = parse_float_span(p);
                    if (*p == ',') {
                        p++;
                        ev->move_t1_cs = ev->start_cs + parse_int_span(p) / 10;
                        if (*p == ',') p++;
                        ev->move_t2_cs = ev->start_cs + parse_int_span(p) / 10;
                    } else {
                        ev->move_t1_cs = ev->start_cs;
                        ev->move_t2_cs = ev->end_cs;
                    }
                    while (*p && *p != ')' && *p != '}') p++;
                    if (*p == ')') p++;
                } else if (strncmp(p, "clip(", 5) == 0 || strncmp(p, "iclip(", 6) == 0) {
                    bool inv = (*p == 'i');
                    p += inv ? 6 : 5;
                    ev->clip.active = true;
                    ev->clip.inverse = inv;
                    // Look ahead to see if vector drawing or 4 numbers
                    const char* q = p;
                    while (*q == ' ') q++;
                    if (*q == 'm' || (*q >= '1' && *q <= '4' && strchr(q, 'm') && strchr(q, 'm') < strchr(q, ')'))) {
                        ev->clip.is_rect = false;
                        int32_t pscale = 1;
                        if (*q >= '1' && *q <= '4') {
                            pscale = parse_int_span(p);
                            if (*p == ',') p++;
                        }
                        const char* close_p = strchr(p, ')');
                        int32_t dlen = close_p ? (int32_t)(close_p - p) : (int32_t)strlen(p);
                        parse_ass_drawing(p, dlen, 0.0f, 0.0f, 1.0f, 1.0f, pscale, &ev->clip.vec_path);
                        p += dlen;
                        if (*p == ')') p++;
                    } else {
                        ev->clip.is_rect = true;
                        ev->clip.rx0 = parse_float_span(p); if (*p == ',') p++;
                        ev->clip.ry0 = parse_float_span(p); if (*p == ',') p++;
                        ev->clip.rx1 = parse_float_span(p); if (*p == ',') p++;
                        ev->clip.ry1 = parse_float_span(p);
                        while (*p && *p != ')' && *p != '}') p++;
                        if (*p == ')') p++;
                    }
                } else if (strncmp(p, "kf", 2) == 0 || strncmp(p, "K", 1) == 0) {
                    if (*p == 'K') p++; else p += 2;
                    int32_t dur = parse_int_span(p);
                    cur.kara_mode = KaraMode::Sweep;
                    cur.start_cs = kara_cursor_cs;
                    cur.dur_cs = dur;
                    kara_cursor_cs += dur;
                } else if (strncmp(p, "ko", 2) == 0) {
                    p += 2;
                    int32_t dur = parse_int_span(p);
                    cur.kara_mode = KaraMode::Outline;
                    cur.start_cs = kara_cursor_cs;
                    cur.dur_cs = dur;
                    kara_cursor_cs += dur;
                } else if (*p == 'k') {
                    p++;
                    int32_t dur = parse_int_span(p);
                    cur.kara_mode = KaraMode::Hard;
                    cur.start_cs = kara_cursor_cs;
                    cur.dur_cs = dur;
                    kara_cursor_cs += dur;
                } else if (strncmp(p, "bord", 4) == 0) {
                    p += 4; cur.border_w = parse_float_span(p);
                } else if (strncmp(p, "shad", 4) == 0) {
                    p += 4; cur.shadow_d = parse_float_span(p);
                } else if (strncmp(p, "blur", 4) == 0) {
                    p += 4; cur.blur_r = parse_float_span(p);
                } else if (strncmp(p, "fscx", 4) == 0) {
                    p += 4; cur.scale_x = parse_float_span(p) * 0.01f;
                } else if (strncmp(p, "fscy", 4) == 0) {
                    p += 4; cur.scale_y = parse_float_span(p) * 0.01f;
                } else if (strncmp(p, "frz", 3) == 0) {
                    p += 3; cur.rot_deg = parse_float_span(p);
                } else if (strncmp(p, "an", 2) == 0) {
                    p += 2; ev->alignment = parse_int_span(p);
                } else if (strncmp(p, "1c", 2) == 0 || *p == 'c') {
                    if (*p == '1') p += 2; else p++;
                    cur.primary = parse_ass_color(p, cur.primary);
                    while (*p && *p != '\\' && *p != '}') p++;
                } else if (strncmp(p, "2c", 2) == 0) {
                    p += 2; cur.secondary = parse_ass_color(p, cur.secondary);
                    while (*p && *p != '\\' && *p != '}') p++;
                } else if (strncmp(p, "3c", 2) == 0) {
                    p += 2; cur.outline = parse_ass_color(p, cur.outline);
                    while (*p && *p != '\\' && *p != '}') p++;
                } else if (strncmp(p, "4c", 2) == 0) {
                    p += 2; cur.back = parse_ass_color(p, cur.back);
                    while (*p && *p != '\\' && *p != '}') p++;
                } else if (strncmp(p, "alpha", 5) == 0) {
                    p += 5;
                    uint8_t a = parse_ass_alpha(p, 255);
                    cur.primary.a = a; cur.secondary.a = a; cur.outline.a = a;
                    while (*p && *p != '\\' && *p != '}') p++;
                } else if (strncmp(p, "1a", 2) == 0) {
                    p += 2; cur.primary.a = parse_ass_alpha(p, cur.primary.a);
                    while (*p && *p != '\\' && *p != '}') p++;
                } else if (strncmp(p, "3a", 2) == 0) {
                    p += 2; cur.outline.a = parse_ass_alpha(p, cur.outline.a);
                    while (*p && *p != '\\' && *p != '}') p++;
                } else if (strncmp(p, "4a", 2) == 0) {
                    p += 2; cur.back.a = parse_ass_alpha(p, cur.back.a);
                    while (*p && *p != '\\' && *p != '}') p++;
                } else if (*p == 'p') {
                    p++;
                    cur.draw_mode = parse_int_span(p);
                } else {
                    while (*p && *p != '\\' && *p != '}') p++;
                }
            }
            if (*p == '}') p++;
        } else {
            if (cur.text_len < (int32_t)sizeof(cur.text) - 1) {
                cur.text[cur.text_len++] = *p;
                cur.text[cur.text_len] = '\0';
            }
            p++;
        }
    }
    if (cur.text_len > 0) {
        push_run(ev, cur);
    }
}

void parse_ass_script(const char* src, Script* out) {
    memset(out, 0, sizeof(*out));
    out->play_res_x = 320;
    out->play_res_y = 180;

    enum { SEC_NONE, SEC_INFO, SEC_STYLES, SEC_EVENTS } sec = SEC_NONE;
    const char* p = src;
    char line[512];

    while (*p) {
        const char* nl = strchr(p, '\n');
        size_t len = nl ? (size_t)(nl - p) : strlen(p);
        if (len >= sizeof(line)) len = sizeof(line) - 1;
        memcpy(line, p, len);
        line[len] = '\0';
        p = nl ? (nl + 1) : (p + len);

        if (len > 0 && line[len - 1] == '\r') line[--len] = '\0';
        if (len == 0 || line[0] == ';') continue;

        if (line[0] == '[') {
            if (strncmp(line, "[Script Info]", 13) == 0) sec = SEC_INFO;
            else if (strncmp(line, "[V4+ Styles]", 12) == 0) sec = SEC_STYLES;
            else if (strncmp(line, "[Events]", 8) == 0) sec = SEC_EVENTS;
            else sec = SEC_NONE;
            continue;
        }

        if (sec == SEC_INFO) {
            if (strncmp(line, "PlayResX:", 9) == 0) {
                const char* v = line + 9;
                out->play_res_x = parse_int_span(v);
            } else if (strncmp(line, "PlayResY:", 9) == 0) {
                const char* v = line + 9;
                out->play_res_y = parse_int_span(v);
            }
        } else if (sec == SEC_STYLES && strncmp(line, "Style:", 6) == 0) {
            if (out->style_count >= 8) continue;
            const char* fs[24];
            int32_t fl[24];
            int32_t nf = split_csv(line + 6, fs, fl, 24);
            if (nf < 20) continue;
            Style& st = out->styles[out->style_count++];
            memset(&st, 0, sizeof(st));
            copy_trimmed(st.name, sizeof(st.name), fs[0], (size_t)fl[0]);
            const char* fp = fs[2]; st.font_size = parse_float_span(fp);
            Color def{255, 255, 255, 255};
            st.primary = parse_ass_color(fs[3], def);
            st.secondary = parse_ass_color(fs[4], def);
            st.outline = parse_ass_color(fs[5], Color{0, 0, 0, 255});
            st.back = parse_ass_color(fs[6], Color{0, 0, 0, 160});
            const char* bp = fs[16]; st.border_w = parse_float_span(bp);
            const char* sp = fs[17]; st.shadow_d = parse_float_span(sp);
            const char* ap = fs[18]; st.alignment = parse_int_span(ap);
            const char* mlp = fs[19]; st.margin_l = parse_int_span(mlp);
            if (nf > 20) { const char* mrp = fs[20]; st.margin_r = parse_int_span(mrp); }
            if (nf > 21) { const char* mvp = fs[21]; st.margin_v = parse_int_span(mvp); }
        } else if (sec == SEC_EVENTS && strncmp(line, "Dialogue:", 9) == 0) {
            if (out->event_count >= 16) continue;
            const char* fs[12];
            int32_t fl[12];
            int32_t nf = split_csv(line + 9, fs, fl, 10);
            if (nf < 10) continue;
            DialogueEvent& ev = out->events[out->event_count++];
            memset(&ev, 0, sizeof(ev));
            const char* lp = fs[0]; ev.layer = parse_int_span(lp);
            ev.start_cs = parse_ass_time_cs(fs[1]);
            ev.end_cs = parse_ass_time_cs(fs[2]);
            copy_trimmed(ev.style_name, sizeof(ev.style_name), fs[3], (size_t)fl[3]);
            const Style* st = find_style(out, ev.style_name);
            Style fallback{"Default", 20.0f, {255,255,255,255}, {255,180,0,255}, {0,0,0,255}, {0,0,0,160}, 2.0f, 2.0f, 2, 16, 16, 12};
            if (!st) st = &fallback;
            ev.alignment = st->alignment;
            ev.clip.vec_path.init(16);
            ev.run_cap = 16;
            ev.runs = (SyllableRun*)glorp_malloc((size_t)ev.run_cap * sizeof(SyllableRun));
            parse_dialogue_text(&ev, st, fs[9]);
        }
    }
}

void parse_ass_drawing(const char* d, int32_t len, float origin_x, float origin_y,
                       float scale_x, float scale_y, int32_t p_scale, Path* out) {
    float div = p_scale > 1 ? (float)(1 << (p_scale - 1)) : 1.0f;
    float sx = scale_x / div;
    float sy = scale_y / div;
    const char* p = d;
    const char* end = d + len;
    char cmd = 'm';
    bool has_contour = false;

    while (p < end) {
        while (p < end && (*p == ' ' || *p == '\t' || *p == '\r' || *p == '\n')) p++;
        if (p >= end) break;
        if (*p == 'm' || *p == 'n' || *p == 'l' || *p == 'b' || *p == 's' || *p == 'p' || *p == 'c') {
            cmd = *p++;
            if (cmd == 'c') {
                if (has_contour) { out->close(); has_contour = false; }
                continue;
            }
            while (p < end && (*p == ' ' || *p == '\t')) p++;
        }
        if (cmd == 'm' || cmd == 'n') {
            float x = origin_x + parse_float_span(p) * sx;
            float y = origin_y + parse_float_span(p) * sy;
            if (cmd == 'm' && has_contour) out->close();
            out->push_move(x, y);
            has_contour = true;
            cmd = 'l';
        } else if (cmd == 'l') {
            float x = origin_x + parse_float_span(p) * sx;
            float y = origin_y + parse_float_span(p) * sy;
            out->push_line(x, y);
        } else if (cmd == 'b') {
            float x1 = origin_x + parse_float_span(p) * sx;
            float y1 = origin_y + parse_float_span(p) * sy;
            float x2 = origin_x + parse_float_span(p) * sx;
            float y2 = origin_y + parse_float_span(p) * sy;
            float x3 = origin_x + parse_float_span(p) * sx;
            float y3 = origin_y + parse_float_span(p) * sy;
            out->push_cubic(x1, y1, x2, y2, x3, y3);
        } else {
            p++;
        }
    }
    if (has_contour) out->close();
}

// Procedural stroke-to-outline vector font for crisp Bezier glyph contours
// Uses cubic/quadratic splines for rounded bowls, serifs, and stems.
static void add_thick_segment(Path* out, float x0, float y0, float x1, float y1, float half_w) {
    float dx = x1 - x0;
    float dy = y1 - y0;
    float len = sqrtf(dx * dx + dy * dy);
    if (len < 1e-4f) return;
    float nx = -dy / len * half_w;
    float ny = dx / len * half_w;
    out->push_move(x0 + nx, y0 + ny);
    out->push_line(x1 + nx, y1 + ny);
    out->push_cubic(x1 + nx + dx / len * half_w * 0.8f, y1 + ny + dy / len * half_w * 0.8f,
                    x1 - nx + dx / len * half_w * 0.8f, y1 - ny + dy / len * half_w * 0.8f,
                    x1 - nx, y1 - ny);
    out->push_line(x0 - nx, y0 - ny);
    out->push_cubic(x0 - nx - dx / len * half_w * 0.8f, y0 - ny - dy / len * half_w * 0.8f,
                    x0 + nx - dx / len * half_w * 0.8f, y0 + ny - dy / len * half_w * 0.8f,
                    x0 + nx, y0 + ny);
    out->close();
}

static void add_ring_oval(Path* out, float cx, float cy, float rx, float ry, float thick) {
    const float k = 0.55228475f;
    // Outer clockwise
    out->push_move(cx + rx, cy);
    out->push_cubic(cx + rx, cy + ry * k, cx + rx * k, cy + ry, cx, cy + ry);
    out->push_cubic(cx - rx * k, cy + ry, cx - rx, cy + ry * k, cx - rx, cy);
    out->push_cubic(cx - rx, cy - ry * k, cx - rx * k, cy - ry, cx, cy - ry);
    out->push_cubic(cx + rx * k, cy - ry, cx + rx, cy - ry * k, cx + rx, cy);
    out->close();
    // Inner counter-clockwise cutout
    float irx = rx - thick > 0.5f ? rx - thick : 0.5f;
    float iry = ry - thick > 0.5f ? ry - thick : 0.5f;
    out->push_move(cx + irx, cy);
    out->push_cubic(cx + irx, cy - iry * k, cx + irx * k, cy - iry, cx, cy - iry);
    out->push_cubic(cx - irx * k, cy - iry, cx - irx, cy - iry * k, cx - irx, cy);
    out->push_cubic(cx - irx, cy + iry * k, cx - irx * k, cy + iry, cx, cy + iry);
    out->push_cubic(cx + irx * k, cy + iry, cx + irx, cy + iry * k, cx + irx, cy);
    out->close();
}

float append_glyph_outline(char ch, float pen_x, float baseline_y, float font_size,
                           float scale_x, float scale_y, Path* out) {
    float h = font_size * scale_y;
    float w = font_size * 0.56f * scale_x;
    float sw = font_size * 0.095f * (scale_x + scale_y) * 0.5f;
    if (sw < 1.1f) sw = 1.1f;

    if (ch == ' ') return w * 0.6f;

    char u = (ch >= 'a' && ch <= 'z') ? (char)(ch - 32) : ch;
    float x0 = pen_x + w * 0.12f;
    float x1 = pen_x + w * 0.88f;
    float xm = (x0 + x1) * 0.5f;
    float y_top = baseline_y - h * 0.78f;
    float y_mid = baseline_y - h * 0.40f;
    float y_bot = baseline_y;

    switch (u) {
        case 'A':
            add_thick_segment(out, x0, y_bot, xm, y_top, sw);
            add_thick_segment(out, xm, y_top, x1, y_bot, sw);
            add_thick_segment(out, x0 + w * 0.18f, y_mid + h * 0.06f, x1 - w * 0.18f, y_mid + h * 0.06f, sw * 0.85f);
            break;
        case 'B':
        case 'R':
            add_thick_segment(out, x0, y_bot, x0, y_top, sw);
            add_thick_segment(out, x0, y_top, xm + w * 0.12f, y_top, sw * 0.9f);
            add_thick_segment(out, xm + w * 0.12f, y_top, x1, (y_top + y_mid) * 0.5f, sw * 0.9f);
            add_thick_segment(out, x1, (y_top + y_mid) * 0.5f, x0, y_mid, sw * 0.9f);
            if (u == 'B') {
                add_thick_segment(out, x0, y_mid, x1, (y_mid + y_bot) * 0.5f, sw * 0.9f);
                add_thick_segment(out, x1, (y_mid + y_bot) * 0.5f, x0, y_bot, sw * 0.9f);
            } else {
                add_thick_segment(out, xm, y_mid, x1, y_bot, sw);
            }
            break;
        case 'C':
        case 'G':
            add_thick_segment(out, x1, y_top + h * 0.1f, xm, y_top, sw);
            add_thick_segment(out, xm, y_top, x0, y_mid, sw);
            add_thick_segment(out, x0, y_mid, xm, y_bot, sw);
            add_thick_segment(out, xm, y_bot, x1, y_bot - h * 0.1f, sw);
            if (u == 'G') add_thick_segment(out, xm, y_mid, x1, y_mid, sw * 0.9f);
            break;
        case 'D':
            add_thick_segment(out, x0, y_bot, x0, y_top, sw);
            add_thick_segment(out, x0, y_top, xm, y_top, sw);
            add_thick_segment(out, xm, y_top, x1, y_mid, sw);
            add_thick_segment(out, x1, y_mid, xm, y_bot, sw);
            add_thick_segment(out, xm, y_bot, x0, y_bot, sw);
            break;
        case 'E':
        case 'F':
            add_thick_segment(out, x0, y_bot, x0, y_top, sw);
            add_thick_segment(out, x0, y_top, x1, y_top, sw * 0.9f);
            add_thick_segment(out, x0, y_mid, x1 - w * 0.12f, y_mid, sw * 0.9f);
            if (u == 'E') add_thick_segment(out, x0, y_bot, x1, y_bot, sw * 0.9f);
            break;
        case 'H':
            add_thick_segment(out, x0, y_bot, x0, y_top, sw);
            add_thick_segment(out, x1, y_bot, x1, y_top, sw);
            add_thick_segment(out, x0, y_mid, x1, y_mid, sw * 0.9f);
            break;
        case 'I':
        case '1':
            add_thick_segment(out, xm, y_bot, xm, y_top, sw);
            add_thick_segment(out, x0 + w * 0.15f, y_top, x1 - w * 0.15f, y_top, sw * 0.8f);
            add_thick_segment(out, x0 + w * 0.15f, y_bot, x1 - w * 0.15f, y_bot, sw * 0.8f);
            break;
        case 'K':
            add_thick_segment(out, x0, y_bot, x0, y_top, sw);
            add_thick_segment(out, x1, y_top, x0, y_mid, sw);
            add_thick_segment(out, x0, y_mid, x1, y_bot, sw);
            break;
        case 'L':
            add_thick_segment(out, x0, y_bot, x0, y_top, sw);
            add_thick_segment(out, x0, y_bot, x1, y_bot, sw * 0.9f);
            break;
        case 'M':
            add_thick_segment(out, x0, y_bot, x0, y_top, sw);
            add_thick_segment(out, x0, y_top, xm, y_mid, sw * 0.9f);
            add_thick_segment(out, xm, y_mid, x1, y_top, sw * 0.9f);
            add_thick_segment(out, x1, y_top, x1, y_bot, sw);
            break;
        case 'N':
            add_thick_segment(out, x0, y_bot, x0, y_top, sw);
            add_thick_segment(out, x0, y_top, x1, y_bot, sw * 0.95f);
            add_thick_segment(out, x1, y_bot, x1, y_top, sw);
            break;
        case 'O':
        case '0':
        case 'Q':
            add_ring_oval(out, xm, (y_top + y_bot) * 0.5f, (x1 - x0) * 0.52f, (y_bot - y_top) * 0.50f, sw * 1.85f);
            if (u == 'Q') add_thick_segment(out, xm, y_mid + h * 0.15f, x1, y_bot + h * 0.05f, sw * 0.8f);
            break;
        case 'P':
            add_thick_segment(out, x0, y_bot, x0, y_top, sw);
            add_thick_segment(out, x0, y_top, x1, y_top + h * 0.15f, sw * 0.9f);
            add_thick_segment(out, x1, y_top + h * 0.15f, x0, y_mid, sw * 0.9f);
            break;
        case 'S':
        case '5':
            add_thick_segment(out, x1, y_top + h * 0.05f, x0, y_top + h * 0.15f, sw * 0.9f);
            add_thick_segment(out, x0, y_top + h * 0.15f, x1, y_mid + h * 0.08f, sw * 0.9f);
            add_thick_segment(out, x1, y_mid + h * 0.08f, x0, y_bot - h * 0.05f, sw * 0.9f);
            break;
        case 'T':
            add_thick_segment(out, x0, y_top, x1, y_top, sw);
            add_thick_segment(out, xm, y_top, xm, y_bot, sw);
            break;
        case 'U':
        case 'V':
            add_thick_segment(out, x0, y_top, xm, y_bot, sw);
            add_thick_segment(out, xm, y_bot, x1, y_top, sw);
            break;
        case 'W':
            add_thick_segment(out, x0, y_top, x0 + w * 0.25f, y_bot, sw * 0.9f);
            add_thick_segment(out, x0 + w * 0.25f, y_bot, xm, y_mid, sw * 0.9f);
            add_thick_segment(out, xm, y_mid, x1 - w * 0.25f, y_bot, sw * 0.9f);
            add_thick_segment(out, x1 - w * 0.25f, y_bot, x1, y_top, sw * 0.9f);
            break;
        case 'X':
            add_thick_segment(out, x0, y_top, x1, y_bot, sw);
            add_thick_segment(out, x1, y_top, x0, y_bot, sw);
            break;
        case 'Y':
            add_thick_segment(out, x0, y_top, xm, y_mid, sw);
            add_thick_segment(out, x1, y_top, xm, y_mid, sw);
            add_thick_segment(out, xm, y_mid, xm, y_bot, sw);
            break;
        case 'Z':
            add_thick_segment(out, x0, y_top, x1, y_top, sw);
            add_thick_segment(out, x1, y_top, x0, y_bot, sw);
            add_thick_segment(out, x0, y_bot, x1, y_bot, sw);
            break;
        case '!':
            add_thick_segment(out, xm, y_top, xm, y_bot - h * 0.22f, sw);
            add_ring_oval(out, xm, y_bot - sw, sw * 1.1f, sw * 1.1f, sw);
            break;
        case '-':
            add_thick_segment(out, x0 + w * 0.1f, y_mid, x1 - w * 0.1f, y_mid, sw * 0.9f);
            break;
        default:
            add_ring_oval(out, xm, (y_top + y_bot) * 0.55f, (x1 - x0) * 0.42f, (y_bot - y_top) * 0.38f, sw * 1.6f);
            break;
    }
    return w;
}

} // namespace ass
