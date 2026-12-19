#ifndef READ_CORPUS_HPP
#define READ_CORPUS_HPP

#include <stdint.h>

enum ReadScenario : uint8_t {
    SCENARIO_ONT_LONG_INDEL = 0,  // Long read with large 40-80bp SV/intron deletion (exercises 2nd affine gap)
    SCENARIO_HIFI_SNPS      = 1,  // High-accuracy read with SNPs & micro-indels
    SCENARIO_CHIMERIC_ZDROP = 2,  // Conserved prefix followed by unrelated chimeric suffix (triggers Z-drop)
    SCENARIO_LARGE_INS      = 3,  // Large structural insertion + homopolymer indels
};

struct AlignmentTask {
    uint8_t *query;
    uint8_t *target;
    int32_t qlen;
    int32_t tlen;
    int32_t bandwidth;
    int32_t zdrop;
    ReadScenario scenario;
};

struct ReadCorpus {
    AlignmentTask *tasks;
    int32_t count;
};

ReadCorpus build_long_read_corpus(uint64_t seed);

#endif // READ_CORPUS_HPP
