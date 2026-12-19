#include "mpd.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <string.h>

static const char *const MPD_VOD_MULTI_PERIOD =
    "<?xml version=\"1.0\" encoding=\"UTF-8\"?>"
    "<MPD type=\"static\" mediaPresentationDuration=\"PT2M0.000S\" minBufferTime=\"PT4.000S\">"
    "  <BaseURL>https://cdn.example.net/dash/v3/</BaseURL>"
    "  <Period id=\"p0\" start=\"PT0S\" duration=\"PT1M0.000S\">"
    "    <AdaptationSet contentType=\"video\" mimeType=\"video/mp4\">"
    "      <BaseURL>video/</BaseURL>"
    "      <SegmentTemplate timescale=\"90000\" startNumber=\"1\" "
    "        initialization=\"$RepresentationID$/init.mp4\" "
    "        media=\"$RepresentationID$/seg-$Number%05d$-$Time$.m4s\">"
    "        <SegmentTimeline>"
    "          <S t=\"0\" d=\"180000\" r=\"14\"/>"
    "          <S d=\"180180\" r=\"4\"/>"
    "          <S d=\"179820\" r=\"9\"/>"
    "        </SegmentTimeline>"
    "      </SegmentTemplate>"
    "      <Representation id=\"v_360p\" bandwidth=\"650000\" width=\"640\" height=\"360\" codecs=\"avc1.4d401e\"/>"
    "      <Representation id=\"v_720p\" bandwidth=\"2400000\" width=\"1280\" height=\"720\" codecs=\"avc1.4d401f\"/>"
    "      <Representation id=\"v_1080p\" bandwidth=\"5200000\" width=\"1920\" height=\"1080\" codecs=\"avc1.640028\"/>"
    "      <Representation id=\"v_2160p\" bandwidth=\"14500000\" width=\"3840\" height=\"2160\" codecs=\"hvc1.1.6.L150\"/>"
    "    </AdaptationSet>"
    "    <AdaptationSet contentType=\"audio\" mimeType=\"audio/mp4\">"
    "      <BaseURL>audio/</BaseURL>"
    "      <SegmentTemplate timescale=\"48000\" startNumber=\"1\" "
    "        initialization=\"$RepresentationID$/init.mp4\" "
    "        media=\"$RepresentationID$/chunk-$Time%09d$.m4a\">"
    "        <SegmentTimeline>"
    "          <S t=\"0\" d=\"96000\" r=\"29\"/>"
    "        </SegmentTimeline>"
    "      </SegmentTemplate>"
    "      <Representation id=\"a_aac_128\" bandwidth=\"128000\" codecs=\"mp4a.40.2\"/>"
    "      <Representation id=\"a_aac_256\" bandwidth=\"256000\" codecs=\"mp4a.40.2\"/>"
    "    </AdaptationSet>"
    "  </Period>"
    "  <Period id=\"p1\" start=\"PT1M0.000S\" duration=\"PT1M0.000S\">"
    "    <AdaptationSet contentType=\"video\" mimeType=\"video/mp4\">"
    "      <SegmentTemplate timescale=\"30000\" startNumber=\"31\" "
    "        initialization=\"p1/$RepresentationID$/init-$Bandwidth$.mp4\" "
    "        media=\"p1/$RepresentationID$/seg-$Number$-$Bandwidth$-$$.m4s\">"
    "        <SegmentTimeline>"
    "          <S t=\"1800000\" d=\"60000\" r=\"28\"/>"
    "          <S d=\"60000\" r=\"-1\"/>"
    "        </SegmentTimeline>"
    "      </SegmentTemplate>"
    "      <Representation id=\"v_480p\" bandwidth=\"1100000\" width=\"854\" height=\"480\" codecs=\"avc1.4d401f\"/>"
    "      <Representation id=\"v_1080p\" bandwidth=\"4800000\" width=\"1920\" height=\"1080\" codecs=\"avc1.640028\"/>"
    "    </AdaptationSet>"
    "  </Period>"
    "</MPD>";

static const char *const MPD_EDGE_VALIDATION =
    "<?xml version=\"1.0\" encoding=\"UTF-8\"?>"
    "<MPD type=\"dynamic\" mediaPresentationDuration=\"PT30S\" minBufferTime=\"PT2S\">"
    "  <BaseURL>https://live.example.net/edge/</BaseURL>"
    "  <Period id=\"live0\" start=\"PT0S\" duration=\"PT30S\">"
    "    <AdaptationSet contentType=\"video\" mimeType=\"video/mp4\">"
    "      <Representation id=\"live_hd\" bandwidth=\"3200000\" width=\"1280\" height=\"720\" codecs=\"avc1.4d401f\">"
    "        <SegmentTemplate timescale=\"1000\" startNumber=\"500\" "
    "          initialization=\"$RepresentationID$/init.mp4\" "
    "          media=\"$RepresentationID$/t_$Time$.m4s\">"
    "          <SegmentTimeline>"
    "            <S t=\"0\" d=\"2000\" r=\"4\"/>"
    "            <S d=\"0\" r=\"1\"/>"
    "            <S t=\"10000\" d=\"2000\" r=\"-5\"/>"
    "            <S t=\"10000\" d=\"2000\" r=\"9\"/>"
    "          </SegmentTimeline>"
    "        </SegmentTemplate>"
    "      </Representation>"
    "      <Representation id=\"live_bad_ts\" bandwidth=\"800000\" width=\"640\" height=\"360\">"
    "        <SegmentTemplate timescale=\"0\" startNumber=\"1\" media=\"bad/$Number%099d$.m4s\">"
    "          <SegmentTimeline><S t=\"0\" d=\"1000\" r=\"2\"/></SegmentTimeline>"
    "        </SegmentTemplate>"
    "      </Representation>"
    "    </AdaptationSet>"
    "  </Period>"
    "</MPD>";

static uint64_t simulate_abr_playback(const MpdTree *tree, uint64_t seed) {
    uint64_t h = glorp_fnv1a64_init();
    h = glorp_fnv1a64_u64(h, tree->media_presentation_duration_ms);
    h = glorp_fnv1a64_u64(h, tree->num_periods);
    h = glorp_fnv1a64_u64(h, tree->validation_errors);

    char url_buf[320];
    uint64_t rng = seed;

    for (uint32_t pi = 0; pi < tree->num_periods; pi++) {
        const PeriodNode *p = &tree->periods[pi];
        for (uint32_t ai = 0; ai < p->num_adapts; ai++) {
            const AdaptationSetNode *a = &p->adapts[ai];
            if (a->num_reps == 0) continue;

            for (uint32_t ri = 0; ri < a->num_reps; ri++) {
                const RepresentationNode *r = &a->reps[ri];
                if (resolve_init_url(tree, p, a, r, url_buf, sizeof(url_buf))) {
                    h = glorp_fnv1a64_u64(h, XXH64(url_buf, strlen(url_buf), 0xDA540001ULL));
                }
            }

            // ABR throughput trace driving representation selection across segments
            uint32_t est_kbps = 1800;
            uint64_t max_segs = a->reps[0].total_segments;
            for (uint64_t seg = 0; seg < max_segs; seg++) {
                uint64_t rnd = glorp_splitmix64(&rng);
                uint32_t sample_kbps = 450u + static_cast<uint32_t>(rnd % 16000u);
                est_kbps = (est_kbps * 3u + sample_kbps) / 4u;

                uint32_t chosen = 0;
                for (uint32_t ri = 0; ri < a->num_reps; ri++) {
                    if (a->reps[ri].bandwidth <= static_cast<uint64_t>(est_kbps) * 850ULL) {
                        chosen = ri;
                    }
                }
                const RepresentationNode *rep = &a->reps[chosen];
                uint64_t st_ms = 0, dur_ms = 0;
                if (resolve_segment_url(tree, p, a, rep, seg, url_buf, sizeof(url_buf), &st_ms, &dur_ms)) {
                    h = glorp_fnv1a64_u64(h, XXH64(url_buf, strlen(url_buf), 0xDA540002ULL));
                    h = glorp_fnv1a64_u64(h, st_ms);
                    h = glorp_fnv1a64_u64(h, dur_ms);

                    // Verify reverse time->segment lookup matches
                    int64_t found_idx = find_segment_for_time_ms(rep, a, (st_ms - p->start_ms) + 10);
                    h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(found_idx));
                }
            }
        }
    }
    return h;
}

extern "C" int atexit(void (*)(void)) { return 0; }

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t hash = glorp_fnv1a64_init();
    MpdTree tree{};

    for (int iter = 0; iter < 16; iter++) {
        if (parse_mpd_manifest(MPD_VOD_MULTI_PERIOD, strlen(MPD_VOD_MULTI_PERIOD), &tree)) {
            hash = glorp_fnv1a64_u64(hash, simulate_abr_playback(&tree, 0x20260000ULL + iter));
        }
        if (parse_mpd_manifest(MPD_EDGE_VALIDATION, strlen(MPD_EDGE_VALIDATION), &tree)) {
            hash = glorp_fnv1a64_u64(hash, simulate_abr_playback(&tree, 0x99990000ULL + iter));
        }
        // Explicitly exercise mpd_validate_fmt_width exception-catch path
        int32_t bad_w = mpd_validate_fmt_width(99);
        int32_t good_w = mpd_validate_fmt_width(5);
        hash = glorp_fnv1a64_u64(hash, static_cast<uint64_t>(static_cast<uint32_t>(bad_w)));
        hash = glorp_fnv1a64_u64(hash, static_cast<uint64_t>(static_cast<uint32_t>(good_w)));
    }

    return hash;
}
