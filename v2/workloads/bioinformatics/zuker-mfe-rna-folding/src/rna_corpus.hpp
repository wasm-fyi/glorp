#ifndef RNA_CORPUS_HPP
#define RNA_CORPUS_HPP

#include <stdint.h>

struct RnaSequence {
    const char *name;
    uint8_t *bases; // encoded 1=A, 2=C, 3=G, 4=U
    int32_t len;
};

struct RnaCorpus {
    RnaSequence *seqs;
    int32_t count;
};

RnaCorpus build_rna_corpus(uint64_t seed);

#endif // RNA_CORPUS_HPP
