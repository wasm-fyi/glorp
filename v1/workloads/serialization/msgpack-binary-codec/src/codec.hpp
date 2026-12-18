#ifndef CODEC_HPP
#define CODEC_HPP

#include "value.hpp"
#include "mpack.h"

namespace mp {

/* Minimal canonical MessagePack serializer (fixint, fixstr, bin8/16/32, ext, timestamp) */
bool encode_minimal(const Value *root, uint8_t *out, size_t cap, size_t *out_len);

/* 256-entry type-byte dispatch table decoder */
Value *decode_dispatch(const uint8_t *in, size_t len);

/* Vendored MPack v1.1.1 bridge: write via mpack_writer_t and parse via mpack_tree_t */
bool encode_via_mpack(const Value *root, uint8_t *out, size_t cap, size_t *out_len);
Value *decode_via_mpack_node(mpack_node_t node);

} // namespace mp

#endif
