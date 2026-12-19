#include "mpd.hpp"
#include "glorp_shim.h"
#include "pugixml.hpp"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static void safe_copy(char *dst, size_t cap, const char *src) {
    if (!src || cap == 0) {
        if (cap > 0) dst[0] = '\0';
        return;
    }
    size_t n = strlen(src);
    if (n >= cap) n = cap - 1;
    memcpy(dst, src, n);
    dst[n] = '\0';
}

static void join_base_url(char *dst, size_t cap, const char *parent, const char *child) {
    if (!child || child[0] == '\0') {
        safe_copy(dst, cap, parent);
        return;
    }
    if (strstr(child, "://") != nullptr || child[0] == '/') {
        safe_copy(dst, cap, child);
        return;
    }
    if (!parent || parent[0] == '\0') {
        safe_copy(dst, cap, child);
        return;
    }
    size_t plen = strlen(parent);
    if (parent[plen - 1] == '/') {
        snprintf(dst, cap, "%s%s", parent, child);
    } else {
        snprintf(dst, cap, "%s/%s", parent, child);
    }
}

uint64_t parse_iso8601_duration_ms(const char *s) {
    if (!s || s[0] != 'P') return 0;
    const char *p = s + 1;
    bool in_time = false;
    double total_sec = 0.0;

    while (*p) {
        if (*p == 'T') {
            in_time = true;
            p++;
            continue;
        }
        char *endp = nullptr;
        double val = strtod(p, &endp);
        if (endp == p) break;
        char unit = *endp;
        if (!in_time && unit == 'D') {
            total_sec += val * 86400.0;
        } else if (in_time && unit == 'H') {
            total_sec += val * 3600.0;
        } else if (in_time && unit == 'M') {
            total_sec += val * 60.0;
        } else if (in_time && unit == 'S') {
            total_sec += val;
        }
        p = (*endp) ? (endp + 1) : endp;
    }
    return static_cast<uint64_t>(total_sec * 1000.0 + 0.5);
}

static void init_tmpl(SegmentTemplateInfo *t) {
    memset(t, 0, sizeof(*t));
    t->timescale = 1;
    t->start_number = 1;
}

static void merge_segment_template(
    const SegmentTemplateInfo &parent,
    pugi::xml_node node,
    SegmentTemplateInfo *out
) {
    *out = parent;
    pugi::xml_node st = node.child("SegmentTemplate");
    if (!st) return;

    if (const char *m = st.attribute("media").value(); m && m[0]) {
        safe_copy(out->media, sizeof(out->media), m);
        out->has_media = true;
    }
    if (const char *ini = st.attribute("initialization").value(); ini && ini[0]) {
        safe_copy(out->initialization, sizeof(out->initialization), ini);
        out->has_init = true;
    }
    if (pugi::xml_attribute ts = st.attribute("timescale")) {
        out->timescale = ts.as_int(out->timescale);
    }
    if (pugi::xml_attribute sn = st.attribute("startNumber")) {
        out->start_number = sn.as_llong(out->start_number);
    }
    if (pugi::xml_attribute pto = st.attribute("presentationTimeOffset")) {
        out->presentation_time_offset = pto.as_llong(out->presentation_time_offset);
    }
}

static TimelineRun *parse_segment_timeline(
    pugi::xml_node st_node,
    int32_t timescale,
    int64_t start_number,
    uint64_t period_dur_ms,
    uint32_t *out_num_runs,
    uint64_t *out_total_segs,
    uint32_t *out_errors
) {
    *out_num_runs = 0;
    *out_total_segs = 0;
    if (!st_node) return nullptr;
    pugi::xml_node tl = st_node.child("SegmentTimeline");
    if (!tl) return nullptr;

    uint32_t cnt = 0;
    for (pugi::xml_node s = tl.child("S"); s; s = s.next_sibling("S")) cnt++;
    if (cnt == 0) return nullptr;

    TimelineRun *runs = static_cast<TimelineRun *>(glorp_calloc(cnt, sizeof(TimelineRun)));
    if (!runs) return nullptr;

    uint64_t cur_t = 0;
    uint64_t cur_num = static_cast<uint64_t>(start_number > 0 ? start_number : 1);
    int64_t period_ticks = (timescale > 0 && period_dur_ms > 0)
        ? static_cast<int64_t>((period_dur_ms * static_cast<uint64_t>(timescale)) / 1000ULL)
        : 0;

    uint32_t idx = 0;
    for (pugi::xml_node s = tl.child("S"); s; s = s.next_sibling("S")) {
        if (pugi::xml_attribute ta = s.attribute("t")) {
            cur_t = ta.as_ullong(cur_t);
        }
        int64_t d = s.attribute("d").as_llong(0);
        int64_t r = s.attribute("r").as_llong(0);
        int64_t rem_ticks = period_ticks > static_cast<int64_t>(cur_t)
            ? (period_ticks - static_cast<int64_t>(cur_t))
            : d;

        int64_t rep_cnt = mpd_validate_timeline_entry(d, r, timescale, rem_ticks);
        if (rep_cnt < 0) {
            (*out_errors)++;
            continue;
        }
        uint64_t u_rep = static_cast<uint64_t>(rep_cnt);
        uint64_t u_dur = static_cast<uint64_t>(d);

        runs[idx].start_time = cur_t;
        runs[idx].duration = u_dur;
        runs[idx].repeat_count = u_rep;
        runs[idx].first_number = cur_num;
        idx++;

        cur_t += u_dur * u_rep;
        cur_num += u_rep;
        *out_total_segs += u_rep;
    }
    *out_num_runs = idx;
    return runs;
}

bool parse_mpd_manifest(const char *xml, size_t xml_len, MpdTree *out_tree) {
    memset(out_tree, 0, sizeof(*out_tree));
    pugi::xml_document doc;
    pugi::xml_parse_result res = doc.load_buffer(xml, xml_len);
    if (!res) return false;

    pugi::xml_node mpd = doc.child("MPD");
    if (!mpd) return false;

    out_tree->media_presentation_duration_ms =
        parse_iso8601_duration_ms(mpd.attribute("mediaPresentationDuration").value());
    out_tree->min_buffer_time_ms =
        parse_iso8601_duration_ms(mpd.attribute("minBufferTime").value());
    out_tree->is_dynamic = strcmp(mpd.attribute("type").value(), "dynamic") == 0;
    safe_copy(out_tree->base_url, sizeof(out_tree->base_url), mpd.child_value("BaseURL"));

    uint32_t np = 0;
    for (pugi::xml_node p = mpd.child("Period"); p; p = p.next_sibling("Period")) np++;
    if (np == 0) return false;

    out_tree->periods = static_cast<PeriodNode *>(glorp_calloc(np, sizeof(PeriodNode)));
    out_tree->num_periods = np;

    SegmentTemplateInfo root_tmpl;
    init_tmpl(&root_tmpl);

    uint32_t pi = 0;
    for (pugi::xml_node pn = mpd.child("Period"); pn; pn = pn.next_sibling("Period"), pi++) {
        PeriodNode &p = out_tree->periods[pi];
        safe_copy(p.id, sizeof(p.id), pn.attribute("id").value());
        p.start_ms = parse_iso8601_duration_ms(pn.attribute("start").value());
        p.duration_ms = parse_iso8601_duration_ms(pn.attribute("duration").value());
        if (p.duration_ms == 0) p.duration_ms = out_tree->media_presentation_duration_ms;

        join_base_url(p.base_url, sizeof(p.base_url), out_tree->base_url, pn.child_value("BaseURL"));
        merge_segment_template(root_tmpl, pn, &p.tmpl);

        uint32_t na = 0;
        for (pugi::xml_node a = pn.child("AdaptationSet"); a; a = a.next_sibling("AdaptationSet")) na++;
        p.num_adapts = na;
        p.adapts = na ? static_cast<AdaptationSetNode *>(glorp_calloc(na, sizeof(AdaptationSetNode))) : nullptr;

        uint32_t ai = 0;
        for (pugi::xml_node an = pn.child("AdaptationSet"); an; an = an.next_sibling("AdaptationSet"), ai++) {
            AdaptationSetNode &a = p.adapts[ai];
            safe_copy(a.content_type, sizeof(a.content_type), an.attribute("contentType").value());
            safe_copy(a.mime_type, sizeof(a.mime_type), an.attribute("mimeType").value());
            join_base_url(a.base_url, sizeof(a.base_url), p.base_url, an.child_value("BaseURL"));
            merge_segment_template(p.tmpl, an, &a.tmpl);

            uint64_t shared_segs = 0;
            a.shared_runs = parse_segment_timeline(
                an.child("SegmentTemplate"),
                a.tmpl.timescale,
                a.tmpl.start_number,
                p.duration_ms,
                &a.num_shared_runs,
                &shared_segs,
                &out_tree->validation_errors
            );

            uint32_t nr = 0;
            for (pugi::xml_node r = an.child("Representation"); r; r = r.next_sibling("Representation")) nr++;
            a.num_reps = nr;
            a.reps = nr ? static_cast<RepresentationNode *>(glorp_calloc(nr, sizeof(RepresentationNode))) : nullptr;

            uint32_t ri = 0;
            for (pugi::xml_node rn = an.child("Representation"); rn; rn = rn.next_sibling("Representation"), ri++) {
                RepresentationNode &r = a.reps[ri];
                safe_copy(r.id, sizeof(r.id), rn.attribute("id").value());
                safe_copy(r.codecs, sizeof(r.codecs), rn.attribute("codecs").value());
                r.bandwidth = rn.attribute("bandwidth").as_uint(0);
                r.width = static_cast<uint16_t>(rn.attribute("width").as_uint(0));
                r.height = static_cast<uint16_t>(rn.attribute("height").as_uint(0));
                join_base_url(r.base_url, sizeof(r.base_url), a.base_url, rn.child_value("BaseURL"));
                merge_segment_template(a.tmpl, rn, &r.tmpl);

                r.runs = parse_segment_timeline(
                    rn.child("SegmentTemplate"),
                    r.tmpl.timescale,
                    r.tmpl.start_number,
                    p.duration_ms,
                    &r.num_runs,
                    &r.total_segments,
                    &out_tree->validation_errors
                );
                if (!r.runs && a.shared_runs) {
                    r.total_segments = shared_segs;
                }
            }
        }
    }
    return true;
}

static void format_u64_padded(uint64_t val, int width, char *buf, size_t cap) {
    char raw[32];
    int n = snprintf(raw, sizeof(raw), "%llu", static_cast<unsigned long long>(val));
    if (n < 0) n = 0;
    int pad = (width > n) ? (width - n) : 0;
    size_t pos = 0;
    for (int i = 0; i < pad && pos + 1 < cap; i++) buf[pos++] = '0';
    for (int i = 0; i < n && pos + 1 < cap; i++) buf[pos++] = raw[i];
    buf[pos] = '\0';
}

static void expand_template(
    const char *base_url,
    const char *tmpl,
    const RepresentationNode *r,
    uint64_t seg_number,
    uint64_t seg_time,
    char *out_url,
    size_t out_cap,
    uint32_t *out_errors
) {
    char expanded[256];
    size_t out_pos = 0;
    size_t tlen = strlen(tmpl);

    for (size_t i = 0; i < tlen && out_pos + 1 < sizeof(expanded);) {
        if (tmpl[i] != '$') {
            expanded[out_pos++] = tmpl[i++];
            continue;
        }
        const char *end = strchr(tmpl + i + 1, '$');
        if (!end) {
            expanded[out_pos++] = tmpl[i++];
            continue;
        }
        size_t tag_len = static_cast<size_t>(end - (tmpl + i + 1));
        if (tag_len == 0) {
            expanded[out_pos++] = '$';
            i += 2;
            continue;
        }

        char tag[64];
        size_t cpy = tag_len < sizeof(tag) - 1 ? tag_len : sizeof(tag) - 1;
        memcpy(tag, tmpl + i + 1, cpy);
        tag[cpy] = '\0';

        char val_buf[64];
        val_buf[0] = '\0';

        if (strcmp(tag, "RepresentationID") == 0) {
            safe_copy(val_buf, sizeof(val_buf), r->id);
        } else if (strcmp(tag, "Bandwidth") == 0) {
            snprintf(val_buf, sizeof(val_buf), "%u", r->bandwidth);
        } else if (strncmp(tag, "Number", 6) == 0) {
            int width = 1;
            const char *pct = strchr(tag + 6, '%');
            if (pct && pct[1] == '0') {
                int w = atoi(pct + 2);
                int32_t vw = mpd_validate_fmt_width(w);
                if (vw < 0) {
                    (*out_errors)++;
                    width = 1;
                } else {
                    width = vw;
                }
            }
            format_u64_padded(seg_number, width, val_buf, sizeof(val_buf));
        } else if (strncmp(tag, "Time", 4) == 0) {
            int width = 1;
            const char *pct = strchr(tag + 4, '%');
            if (pct && pct[1] == '0') {
                int w = atoi(pct + 2);
                int32_t vw = mpd_validate_fmt_width(w);
                if (vw < 0) {
                    (*out_errors)++;
                    width = 1;
                } else {
                    width = vw;
                }
            }
            format_u64_padded(seg_time, width, val_buf, sizeof(val_buf));
        }

        size_t vlen = strlen(val_buf);
        for (size_t k = 0; k < vlen && out_pos + 1 < sizeof(expanded); k++) {
            expanded[out_pos++] = val_buf[k];
        }
        i = static_cast<size_t>(end - tmpl) + 1;
    }
    expanded[out_pos] = '\0';
    join_base_url(out_url, out_cap, base_url, expanded);
}

bool resolve_init_url(
    const MpdTree *tree,
    const PeriodNode *p,
    const AdaptationSetNode *a,
    const RepresentationNode *r,
    char *out_url,
    size_t out_cap
) {
    (void)tree;
    (void)p;
    (void)a;
    if (!r->tmpl.has_init) return false;
    uint32_t dummy_err = 0;
    expand_template(r->base_url, r->tmpl.initialization, r, 0, 0, out_url, out_cap, &dummy_err);
    return true;
}

bool resolve_segment_url(
    const MpdTree *tree,
    const PeriodNode *p,
    const AdaptationSetNode *a,
    const RepresentationNode *r,
    uint64_t seg_index,
    char *out_url,
    size_t out_cap,
    uint64_t *out_seg_start_ms,
    uint64_t *out_seg_dur_ms
) {
    (void)tree;
    (void)p;
    const TimelineRun *runs = r->runs ? r->runs : a->shared_runs;
    uint32_t nruns = r->runs ? r->num_runs : a->num_shared_runs;
    if (!runs || nruns == 0 || !r->tmpl.has_media) return false;

    uint64_t rem = seg_index;
    for (uint32_t i = 0; i < nruns; i++) {
        if (rem < runs[i].repeat_count) {
            uint64_t seg_time = runs[i].start_time + rem * runs[i].duration;
            uint64_t seg_num = runs[i].first_number + rem;
            uint32_t dummy_err = 0;
            expand_template(
                r->base_url,
                r->tmpl.media,
                r,
                seg_num,
                seg_time,
                out_url,
                out_cap,
                &dummy_err
            );
            uint64_t ts = static_cast<uint64_t>(r->tmpl.timescale > 0 ? r->tmpl.timescale : 1);
            *out_seg_start_ms = p->start_ms + (seg_time * 1000ULL) / ts;
            *out_seg_dur_ms = (runs[i].duration * 1000ULL) / ts;
            return true;
        }
        rem -= runs[i].repeat_count;
    }
    return false;
}

int64_t find_segment_for_time_ms(
    const RepresentationNode *r,
    const AdaptationSetNode *a,
    uint64_t time_ms
) {
    const TimelineRun *runs = r->runs ? r->runs : a->shared_runs;
    uint32_t nruns = r->runs ? r->num_runs : a->num_shared_runs;
    if (!runs || nruns == 0) return -1;

    uint64_t ts = static_cast<uint64_t>(r->tmpl.timescale > 0 ? r->tmpl.timescale : 1);
    uint64_t target_ticks = (time_ms * ts) / 1000ULL;

    uint64_t seg_offset = 0;
    for (uint32_t i = 0; i < nruns; i++) {
        uint64_t run_end = runs[i].start_time + runs[i].duration * runs[i].repeat_count;
        if (target_ticks < run_end) {
            uint64_t delta = target_ticks > runs[i].start_time ? (target_ticks - runs[i].start_time) : 0;
            uint64_t sub = delta / runs[i].duration;
            return static_cast<int64_t>(seg_offset + sub);
        }
        seg_offset += runs[i].repeat_count;
    }
    return -1;
}
