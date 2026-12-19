#include "read_corpus.hpp"
#include "glorp_shim.h"

static inline uint8_t rand_base(uint64_t *st) {
    return (uint8_t)(glorp_splitmix64(st) & 3u);
}

static uint8_t *gen_dna(uint64_t *st, int32_t len) {
    uint8_t *s = (uint8_t *)glorp_malloc((size_t)len);
    for (int32_t i = 0; i < len; i++) {
        // Occasional ambiguous N base (~0.3%)
        uint64_t r = glorp_splitmix64(st);
        s[i] = ((r & 511u) == 0) ? 4u : (uint8_t)(r & 3u);
    }
    return s;
}

static AlignmentTask make_task(uint64_t *st, int32_t idx) {
    AlignmentTask task{};
    task.scenario = (ReadScenario)(idx & 3);

    int32_t tlen = 520 + (idx % 5) * 140; // 520..1080 bp reference segments
    uint8_t *target = gen_dna(st, tlen);
    uint8_t *query = (uint8_t *)glorp_malloc((size_t)(tlen + 256));
    int32_t qlen = 0;

    if (task.scenario == SCENARIO_ONT_LONG_INDEL) {
        // Simulate ONT read spanning a 52bp structural deletion + ~4% SNPs + ~2% micro-indels
        int32_t del_start = tlen / 3 + (idx * 17) % 60;
        int32_t del_len = 46 + (idx * 7) % 28;
        for (int32_t i = 0; i < tlen; ) {
            if (i == del_start) {
                i += del_len;
                continue;
            }
            uint64_t r = glorp_splitmix64(st) % 1000u;
            if (r < 42u) {
                query[qlen++] = (uint8_t)((target[i] + 1 + (r % 3)) & 3u);
                i++;
            } else if (r < 54u) {
                query[qlen++] = target[i];
                query[qlen++] = rand_base(st);
                i++;
            } else if (r < 64u && i + 1 < tlen) {
                i += 2;
            } else {
                query[qlen++] = target[i++];
            }
        }
        task.bandwidth = 128;
        task.zdrop = 300;
    } else if (task.scenario == SCENARIO_HIFI_SNPS) {
        // PacBio HiFi read with ~1.5% substitutions and occasional 2-4 bp homopolymer indels
        for (int32_t i = 0; i < tlen; ) {
            uint64_t r = glorp_splitmix64(st) % 1000u;
            if (r < 16u) {
                query[qlen++] = (uint8_t)((target[i] + 1 + (r % 3)) & 3u);
                i++;
            } else if (r < 22u) {
                int32_t rep = 1 + (int32_t)(r & 3u);
                for (int32_t k = 0; k < rep; k++) query[qlen++] = target[i];
                i++;
            } else if (r < 26u && i + 2 < tlen) {
                i += 2;
            } else {
                query[qlen++] = target[i++];
            }
        }
        task.bandwidth = 80;
        task.zdrop = 400;
    } else if (task.scenario == SCENARIO_CHIMERIC_ZDROP) {
        // First 40% aligns closely, then switches to unrelated random chimeric sequence
        // so Z-drop triggers cleanly mid-read!
        int32_t split = (tlen * 4) / 10;
        for (int32_t i = 0; i < split; i++) {
            uint64_t r = glorp_splitmix64(st) % 1000u;
            if (r < 25u) {
                query[qlen++] = (uint8_t)((target[i] + 1) & 3u);
            } else {
                query[qlen++] = target[i];
            }
        }
        int32_t tail_len = tlen - split;
        for (int32_t i = 0; i < tail_len; i++) {
            query[qlen++] = rand_base(st);
        }
        task.bandwidth = 96;
        task.zdrop = 150;
    } else {
        // Large 48-70bp structural insertion in query (exercises long-gap F2 state)
        int32_t ins_pos = (tlen * 2) / 5 + (idx * 13) % 50;
        int32_t ins_len = 48 + (idx * 11) % 24;
        for (int32_t i = 0; i < tlen; ) {
            if (i == ins_pos) {
                for (int32_t k = 0; k < ins_len; k++) {
                    query[qlen++] = rand_base(st);
                }
            }
            uint64_t r = glorp_splitmix64(st) % 1000u;
            if (r < 32u) {
                query[qlen++] = (uint8_t)((target[i] + 2) & 3u);
                i++;
            } else if (r < 40u) {
                i++;
            } else {
                query[qlen++] = target[i++];
            }
        }
        task.bandwidth = 128;
        task.zdrop = 300;
    }

    task.query = query;
    task.target = target;
    task.qlen = qlen;
    task.tlen = tlen;
    return task;
}

ReadCorpus build_long_read_corpus(uint64_t seed) {
    uint64_t st = seed;
    const int32_t count = 20;
    AlignmentTask *tasks = (AlignmentTask *)glorp_malloc((size_t)count * sizeof(AlignmentTask));
    for (int32_t i = 0; i < count; i++) {
        tasks[i] = make_task(&st, i);
    }
    return ReadCorpus{tasks, count};
}
