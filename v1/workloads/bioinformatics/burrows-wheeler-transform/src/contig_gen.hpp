#pragma once

#include <stddef.h>
#include <stdint.h>

namespace contig {

// Generates deterministic synthetic genomic reference contigs ending with sentinel '$'.
void generate_bacterial_contig(uint64_t seed, uint8_t* out, size_t len_with_sentinel);
void generate_eukaryotic_repeat_contig(uint64_t seed, uint8_t* out, size_t len_with_sentinel);
void generate_transposon_mosaic_contig(uint64_t seed, uint8_t* out, size_t len_with_sentinel);
void reverse_complement_contig(const uint8_t* src, uint8_t* dst, size_t len_with_sentinel);

} // namespace contig
