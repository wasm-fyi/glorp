#ifndef CORPUS_HPP
#define CORPUS_HPP

#include <stddef.h>
#include <stdint.h>

struct JsonCorpusDoc {
    uint8_t *data;
    size_t len;
};

JsonCorpusDoc generate_escaped_json_doc(uint64_t seed, size_t target_records);
JsonCorpusDoc generate_nested_tree_doc(uint64_t seed, size_t num_nodes);

#endif
