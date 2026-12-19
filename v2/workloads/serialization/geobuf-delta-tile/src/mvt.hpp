#pragma once
#include <stdint.h>
#include <stddef.h>
#include "quantizer.hpp"

namespace mvt {

enum GeomType : uint32_t {
    GEOM_UNKNOWN = 0,
    GEOM_POINT = 1,
    GEOM_LINESTRING = 2,
    GEOM_POLYGON = 3,
};

enum ValueKind : uint8_t {
    VAL_STRING = 1,
    VAL_FLOAT = 2,
    VAL_DOUBLE = 3,
    VAL_INT = 4,
    VAL_UINT = 5,
    VAL_SINT = 6,
    VAL_BOOL = 7,
};

struct MvtValue {
    ValueKind kind;
    const char* str_ptr;
    uint32_t str_len;
    union {
        float f32;
        double f64;
        int64_t i64;
        uint64_t u64;
        bool b;
    };
};

struct ProtoBuf {
    uint8_t* data;
    size_t len;
    size_t cap;

    void reset(uint8_t* buf, size_t capacity);
    void write_varint(uint64_t v);
    void write_svarint(int64_t v);
    void write_tag(uint32_t field_num, uint32_t wire_type);
    void write_bytes(uint32_t field_num, const uint8_t* src, size_t n);
    void write_packed_u32(uint32_t field_num, const uint32_t* vals, size_t count);
    void write_fixed32(uint32_t v);
    void write_fixed64(uint64_t v);
};

struct DecodedStats {
    uint32_t layer_count;
    uint32_t feature_count;
    uint32_t key_count;
    uint32_t value_count;
    uint32_t total_commands;
    uint32_t total_vertices;
    int64_t sum_signed_area2;
    uint64_t content_hash;
};

// Parses a GeoJSON FeatureCollection string via yyjson, quantizes coordinates
// on the 4096 grid, encodes an MVT v2.1 Layer into `out_tile`, then decodes
// and validates the resulting MVT protobuf binary stream.
bool encode_geojson_layer_and_verify(
    const char* layer_name,
    const char* geojson,
    size_t geojson_len,
    uint8_t* out_tile,
    size_t out_cap,
    size_t* out_len,
    DecodedStats* stats
);

// Decodes a raw MVT v2.1 protobuf Tile buffer and computes structural + geometry hashes.
bool decode_mvt_tile(const uint8_t* buf, size_t len, DecodedStats* stats);

} // namespace mvt
