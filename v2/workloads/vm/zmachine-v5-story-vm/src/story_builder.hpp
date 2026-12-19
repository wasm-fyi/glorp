#ifndef STORY_BUILDER_HPP
#define STORY_BUILDER_HPP

#include <stdint.h>

// Builds a complete Z-Machine v5 big-endian story image (dynamic/static RAM,
// abbreviations, 14-byte v5 object table, property tables, and packed routines)
// into out_buf (size >= 4096). Returns exact image length in bytes (multiple of 4).
uint32_t build_z5_story_image(uint8_t *out_buf, uint32_t cap, uint16_t scenario_seed);

#endif
