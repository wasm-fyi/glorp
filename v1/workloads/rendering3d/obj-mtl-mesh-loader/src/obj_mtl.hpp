#pragma once
#include <stddef.h>
#include <stdint.h>

struct Vec2 {
    float x, y;
};

struct Vec3 {
    float x, y, z;
};

struct Vec4 {
    float x, y, z, w;
};

struct MtlMaterial {
    char name[32];
    float ka[3];
    float kd[3];
    float ks[3];
    float ns;
    float ni;
    float d;
    uint32_t illum;
    uint64_t map_kd_hash;
    uint64_t map_bump_hash;
};

struct ObjVertex {
    Vec3 pos;
    Vec3 norm;
    Vec2 uv;
    Vec4 tangent; // xyz = T, w = handedness (+1 or -1)
};

struct MaterialSpan {
    uint32_t mat_index;
    uint32_t index_offset;
    uint32_t index_count;
};

struct ParsedObjScene {
    MtlMaterial *materials;
    uint32_t material_count;

    ObjVertex *unindexed_verts;
    uint32_t unindexed_count;

    MaterialSpan *spans;
    uint32_t span_count;

    ObjVertex *indexed_verts;
    uint32_t indexed_vert_count;
    uint32_t *indices;
    uint32_t index_count;
};

void synthesize_obj_mtl_corpus(char **out_obj, size_t *out_obj_len, char **out_mtl, size_t *out_mtl_len);
bool parse_mtl_buffer(const char *buf, size_t len, ParsedObjScene *scene);
bool parse_obj_buffer(const char *buf, size_t len, ParsedObjScene *scene);
uint64_t deduplicate_and_build_tbn(ParsedObjScene *scene);
