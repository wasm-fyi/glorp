#ifndef MPD_HPP
#define MPD_HPP

#include <stdint.h>
#include <stddef.h>

extern "C" {
int64_t mpd_validate_timeline_entry(int64_t d, int64_t r, int32_t timescale, int64_t period_ticks);
int32_t mpd_validate_fmt_width(int32_t w);
}

struct SegmentTemplateInfo {
    char media[192];
    char initialization[192];
    int32_t timescale;
    int64_t start_number;
    int64_t presentation_time_offset;
    bool has_media;
    bool has_init;
};

struct TimelineRun {
    uint64_t start_time;
    uint64_t duration;
    uint64_t repeat_count; // number of segments in this RLE run (>= 1)
    uint64_t first_number;
};

struct RepresentationNode {
    char id[32];
    char codecs[32];
    char base_url[128];
    uint32_t bandwidth;
    uint16_t width;
    uint16_t height;
    SegmentTemplateInfo tmpl;
    TimelineRun *runs;
    uint32_t num_runs;
    uint64_t total_segments;
};

struct AdaptationSetNode {
    char content_type[24];
    char mime_type[32];
    char base_url[128];
    SegmentTemplateInfo tmpl;
    TimelineRun *shared_runs;
    uint32_t num_shared_runs;
    RepresentationNode *reps;
    uint32_t num_reps;
};

struct PeriodNode {
    char id[32];
    uint64_t start_ms;
    uint64_t duration_ms;
    char base_url[128];
    SegmentTemplateInfo tmpl;
    AdaptationSetNode *adapts;
    uint32_t num_adapts;
};

struct MpdTree {
    uint64_t media_presentation_duration_ms;
    uint64_t min_buffer_time_ms;
    bool is_dynamic;
    char base_url[128];
    PeriodNode *periods;
    uint32_t num_periods;
    uint32_t validation_errors;
};

uint64_t parse_iso8601_duration_ms(const char *s);
bool parse_mpd_manifest(const char *xml, size_t xml_len, MpdTree *out_tree);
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
);
bool resolve_init_url(
    const MpdTree *tree,
    const PeriodNode *p,
    const AdaptationSetNode *a,
    const RepresentationNode *r,
    char *out_url,
    size_t out_cap
);
int64_t find_segment_for_time_ms(
    const RepresentationNode *r,
    const AdaptationSetNode *a,
    uint64_t time_ms
);

#endif
