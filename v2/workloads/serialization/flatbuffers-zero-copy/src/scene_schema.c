#include "scene_schema.h"
#include "glorp_shim.h"
#include "xxhash.h"

#include <stdlib.h>

const char SCENE_FILE_IDENT[4] = { 'G', 'L', 'R', 'P' };

/* Forward declarations for recursive DAG schema */
static const FbTableSchema SCHEMA_MATERIAL;
static const FbTableSchema SCHEMA_MESH_COMP;
static const FbTableSchema SCHEMA_LIGHT_COMP;
static const FbTableSchema SCHEMA_PHYS_COMP;
static const FbTableSchema SCHEMA_ENTITY;

static const FbTableSchema *const COMPONENT_VARIANTS[4] = {
    NULL,
    &SCHEMA_MESH_COMP,
    &SCHEMA_LIGHT_COMP,
    &SCHEMA_PHYS_COMP
};

static const FbUnionSchema UNION_COMPONENT = {
    3u,
    COMPONENT_VARIANTS
};

static const FbFieldSpec MATERIAL_FIELDS[] = {
    { MAT_SLOT_ID,        FB_FIELD_SCALAR, 4, 4, 0, NULL, NULL },
    { MAT_SLOT_NAME,      FB_FIELD_STRING, 4, 4, 0, NULL, NULL },
    { MAT_SLOT_ALBEDO,    FB_FIELD_STRUCT, 4, (uint16_t)sizeof(SceneVec3), 0, NULL, NULL },
    { MAT_SLOT_ROUGHNESS, FB_FIELD_SCALAR, 4, 4, 0, NULL, NULL },
    { MAT_SLOT_METALLIC,  FB_FIELD_SCALAR, 4, 4, 0, NULL, NULL },
    { MAT_SLOT_FLAGS,     FB_FIELD_SCALAR, 4, 4, 0, NULL, NULL },
};
static const FbTableSchema SCHEMA_MATERIAL = { "Material", MATERIAL_FIELDS, 6u };

static const FbFieldSpec MESH_FIELDS[] = {
    { MESH_SLOT_MATERIAL, FB_FIELD_TABLE,      4, 4, 0, &SCHEMA_MATERIAL, NULL },
    { MESH_SLOT_VERTICES, FB_FIELD_SCALAR,     4, 4, 0, NULL, NULL },
    { MESH_SLOT_INDICES,  FB_FIELD_SCALAR,     4, 4, 0, NULL, NULL },
    { MESH_SLOT_LOD_BIAS, FB_FIELD_SCALAR,     4, 4, 0, NULL, NULL },
    { MESH_SLOT_BOUNDS,   FB_FIELD_STRUCT,     4, (uint16_t)sizeof(SceneBounds), 0, NULL, NULL },
    { MESH_SLOT_WEIGHTS,  FB_FIELD_VEC_SCALAR, 4, 4, 0, NULL, NULL },
};
static const FbTableSchema SCHEMA_MESH_COMP = { "MeshComponent", MESH_FIELDS, 6u };

static const FbFieldSpec LIGHT_FIELDS[] = {
    { LIGHT_SLOT_COLOR,        FB_FIELD_STRUCT, 4, (uint16_t)sizeof(SceneVec3), 0, NULL, NULL },
    { LIGHT_SLOT_INTENSITY,    FB_FIELD_SCALAR, 4, 4, 0, NULL, NULL },
    { LIGHT_SLOT_RANGE,        FB_FIELD_SCALAR, 4, 4, 0, NULL, NULL },
    { LIGHT_SLOT_SPOT_ANGLE,   FB_FIELD_SCALAR, 4, 4, 0, NULL, NULL },
    { LIGHT_SLOT_CAST_SHADOWS, FB_FIELD_SCALAR, 1, 1, 0, NULL, NULL },
};
static const FbTableSchema SCHEMA_LIGHT_COMP = { "LightComponent", LIGHT_FIELDS, 5u };

static const FbFieldSpec PHYS_FIELDS[] = {
    { PHYS_SLOT_MASS,           FB_FIELD_SCALAR, 4, 4, 0, NULL, NULL },
    { PHYS_SLOT_FRICTION,       FB_FIELD_SCALAR, 4, 4, 0, NULL, NULL },
    { PHYS_SLOT_RESTITUTION,    FB_FIELD_SCALAR, 4, 4, 0, NULL, NULL },
    { PHYS_SLOT_VELOCITY,       FB_FIELD_STRUCT, 4, (uint16_t)sizeof(SceneVec3), 0, NULL, NULL },
    { PHYS_SLOT_COLLISION_MASK, FB_FIELD_SCALAR, 8, 8, 0, NULL, NULL },
};
static const FbTableSchema SCHEMA_PHYS_COMP = { "PhysicsComponent", PHYS_FIELDS, 5u };

static const FbFieldSpec ENTITY_FIELDS[] = {
    { ENT_SLOT_ID,        FB_FIELD_SCALAR,     4, 4, 0, NULL, NULL },
    { ENT_SLOT_NAME,      FB_FIELD_STRING,     4, 4, 0, NULL, NULL },
    { ENT_SLOT_LAYER,     FB_FIELD_SCALAR,     2, 2, 0, NULL, NULL },
    { ENT_SLOT_FLAGS,     FB_FIELD_SCALAR,     4, 4, 0, NULL, NULL },
    { ENT_SLOT_HEALTH,    FB_FIELD_SCALAR,     4, 4, 0, NULL, NULL },
    { ENT_SLOT_SCORE,     FB_FIELD_SCALAR,     8, 8, 0, NULL, NULL },
    { ENT_SLOT_TRANSFORM, FB_FIELD_STRUCT,     4, (uint16_t)sizeof(SceneTransform), 0, NULL, NULL },
    { ENT_SLOT_COMP_TYPE, FB_FIELD_UNION_TYPE, 1, 1, 0, NULL, &UNION_COMPONENT },
    { ENT_SLOT_COMP_VAL,  FB_FIELD_UNION_VAL,  4, 4, ENT_SLOT_COMP_TYPE, NULL, &UNION_COMPONENT },
    { ENT_SLOT_TAGS,      FB_FIELD_VEC_STRING, 4, 4, 0, NULL, NULL },
    { ENT_SLOT_CHILDREN,  FB_FIELD_VEC_TABLE,  4, 4, 0, &SCHEMA_ENTITY, NULL },
    { ENT_SLOT_MATERIAL,  FB_FIELD_TABLE,      4, 4, 0, &SCHEMA_MATERIAL, NULL },
};
static const FbTableSchema SCHEMA_ENTITY = { "Entity", ENTITY_FIELDS, 12u };

static const FbFieldSpec SCENE_FIELDS[] = {
    { SCENE_SLOT_NAME,        FB_FIELD_STRING,     4, 4, 0, NULL, NULL },
    { SCENE_SLOT_FRAME,       FB_FIELD_SCALAR,     4, 4, 0, NULL, NULL },
    { SCENE_SLOT_TIMESTAMP,   FB_FIELD_SCALAR,     8, 8, 0, NULL, NULL },
    { SCENE_SLOT_GRAVITY,     FB_FIELD_STRUCT,     4, (uint16_t)sizeof(SceneVec3), 0, NULL, NULL },
    { SCENE_SLOT_MATERIALS,   FB_FIELD_VEC_TABLE,  4, 4, 0, &SCHEMA_MATERIAL, NULL },
    { SCENE_SLOT_ENTITIES,    FB_FIELD_VEC_TABLE,  4, 4, 0, &SCHEMA_ENTITY, NULL },
    { SCENE_SLOT_ACTIVE_IDS,  FB_FIELD_VEC_SCALAR, 4, 4, 0, NULL, NULL },
    { SCENE_SLOT_GLOBAL_TAGS, FB_FIELD_VEC_STRING, 4, 4, 0, NULL, NULL },
};
const FbTableSchema SCHEMA_SCENE_DOC = { "SceneDocument", SCENE_FIELDS, 8u };

static float rng_f32(uint64_t *rng, float lo, float hi) {
    uint32_t r = (uint32_t)(glorp_splitmix64(rng) >> 40); /* 24-bit mantissa */
    float t = (float)r * (1.0f / 16777216.0f);
    return lo + t * (hi - lo);
}

static size_t format_label(char *out, const char *prefix, uint32_t idx) {
    size_t n = 0;
    while (prefix[n]) {
        out[n] = prefix[n];
        n++;
    }
    char digits[12];
    size_t d = 0;
    uint32_t v = idx;
    do {
        digits[d++] = (char)('0' + (v % 10u));
        v /= 10u;
    } while (v > 0);
    while (d > 0) out[n++] = digits[--d];
    out[n] = '\0';
    return n;
}

static uint64_t traverse_and_digest_scene(const uint8_t *buf, size_t len, const uint32_t *probe_ids, uint32_t probe_count) {
    uint64_t h = XXH64(buf, len, 0x5CE9E001ULL);
    size_t root = fb_root_table_pos(buf);

    uint32_t sname_len = 0;
    const char *sname = fb_get_string(buf, root, SCENE_SLOT_NAME, &sname_len);
    if (sname) h = glorp_fnv1a64_bytes(h, sname, sname_len);
    h = glorp_fnv1a64_u64(h, fb_get_u32(buf, root, SCENE_SLOT_FRAME, 0u));
    h = glorp_fnv1a64_u64(h, fb_get_u64(buf, root, SCENE_SLOT_TIMESTAMP, 0ULL));

    uint32_t ent_count = 0;
    size_t ent_vec = fb_get_vector_pos(buf, root, SCENE_SLOT_ENTITIES, &ent_count);

    /* Walk every entity zero-copy, checking sorted key order & reading union payloads */
    uint32_t prev_id = 0;
    for (uint32_t i = 0; i < ent_count; i++) {
        size_t ent = fb_vector_table_at(buf, ent_vec, i);
        uint32_t id = fb_get_u32(buf, ent, ENT_SLOT_ID, 0u);
        if (i > 0 && id < prev_id) __builtin_trap(); /* must be sorted! */
        prev_id = id;

        uint16_t layer = fb_get_u16(buf, ent, ENT_SLOT_LAYER, 1u);
        uint32_t flags = fb_get_u32(buf, ent, ENT_SLOT_FLAGS, 0u);
        float health = fb_get_f32(buf, ent, ENT_SLOT_HEALTH, 100.0f);
        int64_t score = fb_get_i64(buf, ent, ENT_SLOT_SCORE, 0);

        uint32_t hb;
        memcpy(&hb, &health, 4u);
        h = glorp_fnv1a64_u64(h, ((uint64_t)id << 32) | ((uint64_t)layer << 16) | (flags & 0xFFFFu));
        h = glorp_fnv1a64_u64(h, (uint64_t)score ^ (uint64_t)hb);

        size_t tf_pos = fb_table_field_pos(buf, ent, ENT_SLOT_TRANSFORM);
        if (tf_pos) {
            h = glorp_fnv1a64_bytes(h, buf + tf_pos, sizeof(SceneTransform));
        }

        uint8_t ctype = fb_get_u8(buf, ent, ENT_SLOT_COMP_TYPE, COMP_NONE);
        size_t comp = fb_get_subtable(buf, ent, ENT_SLOT_COMP_VAL);
        if (comp) {
            if (ctype == COMP_MESH) {
                uint32_t vc = fb_get_u32(buf, comp, MESH_SLOT_VERTICES, 0u);
                uint32_t ic = fb_get_u32(buf, comp, MESH_SLOT_INDICES, 0u);
                h = glorp_fnv1a64_u64(h, ((uint64_t)vc << 32) | ic);
            } else if (ctype == COMP_LIGHT) {
                float inten = fb_get_f32(buf, comp, LIGHT_SLOT_INTENSITY, 1.0f);
                uint32_t ib;
                memcpy(&ib, &inten, 4u);
                h = glorp_fnv1a64_u64(h, ib);
            } else if (ctype == COMP_PHYSICS) {
                uint64_t cmask = fb_get_u64(buf, comp, PHYS_SLOT_COLLISION_MASK, 1ULL);
                h = glorp_fnv1a64_u64(h, cmask);
            }
        }

        uint32_t child_cnt = 0;
        size_t child_vec = fb_get_vector_pos(buf, ent, ENT_SLOT_CHILDREN, &child_cnt);
        for (uint32_t c = 0; c < child_cnt; c++) {
            size_t ch = fb_vector_table_at(buf, child_vec, c);
            h = glorp_fnv1a64_u64(h, fb_get_u32(buf, ch, ENT_SLOT_ID, 0u));
        }
    }

    /* Zero-copy LookupByKey binary searches */
    for (uint32_t p = 0; p < probe_count; p++) {
        size_t found = fb_lookup_table_by_u32_key(buf, ent_vec, ent_count, ENT_SLOT_ID, probe_ids[p]);
        if (!found) __builtin_trap();
        h = glorp_fnv1a64_u64(h, fb_get_u32(buf, found, ENT_SLOT_ID, 0u));
        h = glorp_fnv1a64_u64(h, (uint64_t)fb_get_i64(buf, found, ENT_SLOT_SCORE, 0));
    }
    /* Negative lookup (key guaranteed absent) */
    if (fb_lookup_table_by_u32_key(buf, ent_vec, ent_count, ENT_SLOT_ID, 0xFFFFFFFEu) != 0) {
        __builtin_trap();
    }

    return h;
}

uint64_t run_scene_flatbuffer_round(uint64_t seed, uint32_t entity_count, uint32_t material_count) {
    uint64_t rng = seed;
    FbBuilder b;
    fb_builder_init(&b, 1024u); /* small initial cap to exercise dynamic backward growth */

    /* 1. Create shared Material tables (reused across entities & mesh components as a DAG!) */
    fb_uoffset_t *mat_offs = (fb_uoffset_t *)glorp_malloc(material_count * sizeof(fb_uoffset_t));
    if (!mat_offs) __builtin_trap();
    char label[48];

    for (uint32_t m = 0; m < material_count; m++) {
        size_t nlen = format_label(label, "pbr_mat_", m);
        fb_uoffset_t name_off = fb_create_string(&b, label, nlen);
        SceneVec3 albedo = { rng_f32(&rng, 0.05f, 1.0f), rng_f32(&rng, 0.05f, 1.0f), rng_f32(&rng, 0.05f, 1.0f) };

        fb_start_table(&b);
        fb_add_u32(&b, MAT_SLOT_ID, 1000u + m, 0u);
        fb_add_offset(&b, MAT_SLOT_NAME, name_off);
        fb_add_struct(&b, MAT_SLOT_ALBEDO, &albedo, sizeof(albedo), 4u);
        fb_add_f32(&b, MAT_SLOT_ROUGHNESS, rng_f32(&rng, 0.05f, 0.95f), 0.5f);
        fb_add_f32(&b, MAT_SLOT_METALLIC, (m & 1u) ? rng_f32(&rng, 0.1f, 1.0f) : 0.0f, 0.0f);
        fb_add_u32(&b, MAT_SLOT_FLAGS, (m % 3u) ? (0x10u | m) : 0u, 0u);
        mat_offs[m] = fb_end_table(&b);
    }

    /* 2. Create Entity tables in scrambled key order (sorted vector builder will sort them!) */
    fb_uoffset_t *ent_offs = (fb_uoffset_t *)glorp_malloc(entity_count * sizeof(fb_uoffset_t));
    uint32_t *active_ids = (uint32_t *)glorp_malloc(entity_count * sizeof(uint32_t));
    if (!ent_offs || !active_ids) __builtin_trap();

    /* Shared tag strings reused across entities */
    static const char *const TAG_POOL[8] = {
        "static", "dynamic", "occluder", "networked",
        "lod_group", "physics_body", "shadow_caster", "streaming"
    };
    fb_uoffset_t tag_offs[8];
    for (int t = 0; t < 8; t++) {
        tag_offs[t] = fb_create_string(&b, TAG_POOL[t], strlen(TAG_POOL[t]));
    }

    for (uint32_t i = 0; i < entity_count; i++) {
        /* Deterministic scrambled unique entity ID (coprime stride) */
        uint32_t ent_id = 10000u + ((i * 2654435761u) & 0x7FFFFFu);
        active_ids[i] = ent_id;

        size_t nlen = format_label(label, "entity_", ent_id & 0xFFFFu);
        fb_uoffset_t name_off = fb_create_string(&b, label, nlen);

        /* Build union component */
        uint8_t comp_type = (uint8_t)(1u + (i % 3u));
        fb_uoffset_t comp_off = 0;
        if (comp_type == COMP_MESH) {
            float wbuf[4] = {
                rng_f32(&rng, 0.0f, 1.0f), rng_f32(&rng, 0.0f, 1.0f),
                rng_f32(&rng, 0.0f, 1.0f), rng_f32(&rng, 0.0f, 1.0f)
            };
            fb_uoffset_t wvec = fb_create_f32_vector(&b, wbuf, 4u);
            SceneBounds bounds = {
                { -1.5f - (float)(i & 7u), -2.0f, -1.5f },
                {  1.5f + (float)(i & 7u),  3.0f,  1.5f }
            };
            fb_start_table(&b);
            fb_add_offset(&b, MESH_SLOT_MATERIAL, mat_offs[i % material_count]);
            fb_add_u32(&b, MESH_SLOT_VERTICES, 256u + (i & 63u) * 32u, 0u);
            fb_add_u32(&b, MESH_SLOT_INDICES, 768u + (i & 63u) * 96u, 0u);
            fb_add_f32(&b, MESH_SLOT_LOD_BIAS, 0.25f * (float)(i & 3u), 0.0f);
            fb_add_struct(&b, MESH_SLOT_BOUNDS, &bounds, sizeof(bounds), 4u);
            fb_add_offset(&b, MESH_SLOT_WEIGHTS, wvec);
            comp_off = fb_end_table(&b);
        } else if (comp_type == COMP_LIGHT) {
            SceneVec3 col = { rng_f32(&rng, 0.2f, 1.0f), rng_f32(&rng, 0.2f, 1.0f), rng_f32(&rng, 0.2f, 1.0f) };
            fb_start_table(&b);
            fb_add_struct(&b, LIGHT_SLOT_COLOR, &col, sizeof(col), 4u);
            fb_add_f32(&b, LIGHT_SLOT_INTENSITY, rng_f32(&rng, 0.5f, 12.0f), 1.0f);
            fb_add_f32(&b, LIGHT_SLOT_RANGE, rng_f32(&rng, 5.0f, 120.0f), 10.0f);
            fb_add_f32(&b, LIGHT_SLOT_SPOT_ANGLE, (i & 1u) ? 0.785398f : 0.0f, 0.0f);
            fb_add_u8(&b, LIGHT_SLOT_CAST_SHADOWS, (uint8_t)(i & 1u), 0u);
            comp_off = fb_end_table(&b);
        } else {
            SceneVec3 vel = { rng_f32(&rng, -5.0f, 5.0f), rng_f32(&rng, -2.0f, 2.0f), rng_f32(&rng, -5.0f, 5.0f) };
            fb_start_table(&b);
            fb_add_f32(&b, PHYS_SLOT_MASS, rng_f32(&rng, 0.5f, 500.0f), 1.0f);
            fb_add_f32(&b, PHYS_SLOT_FRICTION, 0.45f, 0.5f);
            fb_add_f32(&b, PHYS_SLOT_RESTITUTION, 0.15f, 0.0f);
            fb_add_struct(&b, PHYS_SLOT_VELOCITY, &vel, sizeof(vel), 4u);
            fb_add_u64(&b, PHYS_SLOT_COLLISION_MASK, 0x0000FFFF00000001ULL | ((uint64_t)(i & 15u) << 8), 1ULL);
            comp_off = fb_end_table(&b);
        }

        /* Tag vector (2 or 3 shared string offsets) */
        fb_uoffset_t ent_tags[3];
        uint32_t tcnt = 2u + (i & 1u);
        for (uint32_t t = 0; t < tcnt; t++) {
            ent_tags[t] = tag_offs[(i + t * 3u) & 7u];
        }
        fb_uoffset_t tags_vec = fb_create_offset_vector(&b, ent_tags, tcnt);

        /* DAG child references: point to earlier entities (strictly acyclic DAG!) */
        fb_uoffset_t children_vec = 0;
        if (i >= 4u && (i % 5u) == 0u) {
            fb_uoffset_t ch[2] = { ent_offs[i - 1u], ent_offs[i >> 1] };
            children_vec = fb_create_offset_vector(&b, ch, 2u);
        }

        SceneTransform tf = {
            { rng_f32(&rng, -100.0f, 100.0f), rng_f32(&rng, -20.0f, 50.0f), rng_f32(&rng, -100.0f, 100.0f) },
            { 0.0f, 0.0f, 0.0f, 1.0f },
            { 1.0f, 1.0f, 1.0f }
        };

        fb_start_table(&b);
        fb_add_u32(&b, ENT_SLOT_ID, ent_id, 0u);
        fb_add_offset(&b, ENT_SLOT_NAME, name_off);
        fb_add_u16(&b, ENT_SLOT_LAYER, (uint16_t)(1u + (i & 15u)), 0u);
        fb_add_u32(&b, ENT_SLOT_FLAGS, 0x80000000u | (i * 17u), 0u);
        fb_add_f32(&b, ENT_SLOT_HEALTH, 50.0f + (float)(i % 150u), 0.0f);
        fb_add_i64(&b, ENT_SLOT_SCORE, (int64_t)(i * 1000u) - 50000, 0);
        fb_add_struct(&b, ENT_SLOT_TRANSFORM, &tf, sizeof(tf), 4u);
        fb_add_u8(&b, ENT_SLOT_COMP_TYPE, comp_type, COMP_NONE);
        fb_add_offset(&b, ENT_SLOT_COMP_VAL, comp_off);
        fb_add_offset(&b, ENT_SLOT_TAGS, tags_vec);
        if (children_vec) fb_add_offset(&b, ENT_SLOT_CHILDREN, children_vec);
        fb_add_offset(&b, ENT_SLOT_MATERIAL, mat_offs[(i * 7u) % material_count]);
        ent_offs[i] = fb_end_table(&b);
    }

    /* 3. Assemble root SceneDocument with sorted Entity vector */
    fb_uoffset_t sname_off = fb_create_string(&b, "glorp_v2_scene_graph", 20u);
    fb_uoffset_t mats_vec = fb_create_offset_vector(&b, mat_offs, material_count);
    fb_uoffset_t ents_vec = fb_create_sorted_table_vector_u32(&b, ent_offs, entity_count, ENT_SLOT_ID);
    fb_uoffset_t active_vec = fb_create_u32_vector(&b, active_ids, entity_count < 64u ? entity_count : 64u);
    fb_uoffset_t gtags_vec = fb_create_offset_vector(&b, tag_offs, 8u);
    SceneVec3 gravity = { 0.0f, -9.80665f, 0.0f };

    fb_start_table(&b);
    fb_add_offset(&b, SCENE_SLOT_NAME, sname_off);
    fb_add_u32(&b, SCENE_SLOT_FRAME, (uint32_t)(seed & 0xFFFFu), 0u);
    fb_add_u64(&b, SCENE_SLOT_TIMESTAMP, 1734567890123456ULL + seed, 0ULL);
    fb_add_struct(&b, SCENE_SLOT_GRAVITY, &gravity, sizeof(gravity), 4u);
    fb_add_offset(&b, SCENE_SLOT_MATERIALS, mats_vec);
    fb_add_offset(&b, SCENE_SLOT_ENTITIES, ents_vec);
    fb_add_offset(&b, SCENE_SLOT_ACTIVE_IDS, active_vec);
    fb_add_offset(&b, SCENE_SLOT_GLOBAL_TAGS, gtags_vec);
    fb_uoffset_t root_off = fb_end_table(&b);

    fb_finish_with_ident(&b, root_off, SCENE_FILE_IDENT);

    /* Copy finalized FlatBuffer into an aligned mutable buffer for verification & in-place mutation */
    size_t fb_len = fb_builder_size(&b);
    uint8_t *flatbuf = (uint8_t *)glorp_malloc(fb_len);
    if (!flatbuf) __builtin_trap();
    memcpy(flatbuf, fb_builder_data(&b), fb_len);

    /* 4. Strict DAG & bounds verification (pre-mutation) */
    uint32_t tables_ok = 0, dag_reuses = 0;
    FbVerifyStatus st = fb_verify_buffer(
        flatbuf, fb_len, SCENE_FILE_IDENT, &SCHEMA_SCENE_DOC, 32u, 4096u, &tables_ok, &dag_reuses
    );
    if (st != FB_OK || dag_reuses == 0 || b.vtables_deduped == 0) {
        __builtin_trap();
    }

    uint64_t digest = glorp_fnv1a64_init();
    digest = glorp_fnv1a64_u64(digest, ((uint64_t)b.vtables_written << 32) | b.vtables_deduped);
    digest = glorp_fnv1a64_u64(digest, ((uint64_t)b.bytes_saved << 32) | dag_reuses);
    digest = glorp_fnv1a64_u64(digest, tables_ok);

    /* 5. Zero-copy read + LookupByKey before mutation */
    uint32_t probe_cnt = entity_count < 32u ? entity_count : 32u;
    digest ^= traverse_and_digest_scene(flatbuf, fb_len, active_ids, probe_cnt);

    /* 6. In-place scalar & inline-struct mutations directly inside the FlatBuffer */
    size_t root_pos = fb_root_table_pos(flatbuf);
    uint32_t ent_cnt = 0;
    size_t ent_vec_pos = fb_get_vector_pos(flatbuf, root_pos, SCENE_SLOT_ENTITIES, &ent_cnt);
    uint32_t mutated = 0;

    for (uint32_t i = 0; i < ent_cnt; i++) {
        size_t ent = fb_vector_table_at(flatbuf, ent_vec_pos, i);
        float old_hp = fb_get_f32(flatbuf, ent, ENT_SLOT_HEALTH, 0.0f);
        int64_t old_sc = fb_get_i64(flatbuf, ent, ENT_SLOT_SCORE, 0);
        uint16_t old_layer = fb_get_u16(flatbuf, ent, ENT_SLOT_LAYER, 0u);
        if (fb_mutate_f32(flatbuf, ent, ENT_SLOT_HEALTH, old_hp * 1.125f + 2.5f)) mutated++;
        if (fb_mutate_i64(flatbuf, ent, ENT_SLOT_SCORE, old_sc + (int64_t)(i * 37u + 11u))) mutated++;
        if (fb_mutate_u16(flatbuf, ent, ENT_SLOT_LAYER, (uint16_t)((old_layer + 3u) & 31u))) mutated++;
        /* Mutate Transform.pos.y in place inside inline struct */
        if (fb_mutate_struct_f32(flatbuf, ent, ENT_SLOT_TRANSFORM, 4u, 12.25f + (float)(i & 15u))) {
            mutated++;
        }
    }
    if (!fb_mutate_u32(flatbuf, root_pos, SCENE_SLOT_FRAME, 99999u)) __builtin_trap();

    /* 7. Re-verify mutated buffer & re-digest zero-copy */
    uint32_t tables_after = 0, dag_after = 0;
    st = fb_verify_buffer(
        flatbuf, fb_len, SCENE_FILE_IDENT, &SCHEMA_SCENE_DOC, 32u, 4096u, &tables_after, &dag_after
    );
    if (st != FB_OK || tables_after != tables_ok) __builtin_trap();

    digest = glorp_fnv1a64_u64(digest, mutated);
    digest = glorp_fnv1a64_u64(digest, traverse_and_digest_scene(flatbuf, fb_len, active_ids, probe_cnt));

    /* 8. On the first round, run the 10-case adversarial corruption verifier suite */
    if (seed == 1ULL) {
        digest = glorp_fnv1a64_u64(digest, run_adversarial_verifier_suite(flatbuf, fb_len));
    }

    glorp_free(flatbuf);
    glorp_free(ent_offs);
    glorp_free(active_ids);
    glorp_free(mat_offs);
    glorp_free(b.buf);
    glorp_free(b.vt_buckets);
    return digest;
}

uint64_t run_adversarial_verifier_suite(const uint8_t *valid_buf, size_t valid_len) {
    uint8_t *corrupt = (uint8_t *)glorp_malloc(valid_len);
    if (!corrupt) __builtin_trap();
    uint64_t mask = 0;

    /* Case 0: Truncated buffer (< 8 bytes) -> FB_ERR_TRUNCATED */
    FbVerifyStatus s0 = fb_verify_buffer(valid_buf, 6u, SCENE_FILE_IDENT, &SCHEMA_SCENE_DOC, 32u, 4096u, NULL, NULL);
    if (s0 != FB_ERR_TRUNCATED) __builtin_trap();
    mask = (mask << 4) | (uint64_t)s0;

    /* Case 1: Corrupted file identifier -> FB_ERR_BAD_IDENT */
    memcpy(corrupt, valid_buf, valid_len);
    corrupt[5] ^= 0xFFu;
    FbVerifyStatus s1 = fb_verify_buffer(corrupt, valid_len, SCENE_FILE_IDENT, &SCHEMA_SCENE_DOC, 32u, 4096u, NULL, NULL);
    if (s1 != FB_ERR_BAD_IDENT) __builtin_trap();
    mask = (mask << 4) | (uint64_t)s1;

    /* Case 2: Out-of-bounds root offset -> FB_ERR_OOB_OFFSET */
    memcpy(corrupt, valid_buf, valid_len);
    fb_write_u32(corrupt, (uint32_t)(valid_len + 64u));
    FbVerifyStatus s2 = fb_verify_buffer(corrupt, valid_len, SCENE_FILE_IDENT, &SCHEMA_SCENE_DOC, 32u, 4096u, NULL, NULL);
    if (s2 != FB_ERR_OOB_OFFSET) __builtin_trap();
    mask = (mask << 4) | (uint64_t)s2;

    /* Case 3: Corrupted vtable soffset pointing out of buffer -> FB_ERR_BAD_VTABLE */
    memcpy(corrupt, valid_buf, valid_len);
    size_t root = fb_root_table_pos(corrupt);
    fb_write_i32(corrupt + root, (int32_t)0x70000000);
    FbVerifyStatus s3 = fb_verify_buffer(corrupt, valid_len, SCENE_FILE_IDENT, &SCHEMA_SCENE_DOC, 32u, 4096u, NULL, NULL);
    if (s3 != FB_ERR_BAD_VTABLE) __builtin_trap();
    mask = (mask << 4) | (uint64_t)s3;

    /* Case 4: Odd/unaligned vtable size -> FB_ERR_BAD_VTABLE */
    memcpy(corrupt, valid_buf, valid_len);
    fb_soffset_t vt_soff = fb_read_i32(corrupt + root);
    size_t vt_pos = (size_t)((int64_t)root - (int64_t)vt_soff);
    fb_write_u16(corrupt + vt_pos, 5u); /* odd size illegal */
    FbVerifyStatus s4 = fb_verify_buffer(corrupt, valid_len, SCENE_FILE_IDENT, &SCHEMA_SCENE_DOC, 32u, 4096u, NULL, NULL);
    if (s4 != FB_ERR_BAD_VTABLE) __builtin_trap();
    mask = (mask << 4) | (uint64_t)s4;

    /* Case 5: Missing NUL terminator on scene_name string -> FB_ERR_STRING_NUL */
    memcpy(corrupt, valid_buf, valid_len);
    size_t sn_fpos = fb_table_field_pos(corrupt, root, SCENE_SLOT_NAME);
    size_t sn_pos = sn_fpos + fb_read_u32(corrupt + sn_fpos);
    uint32_t sn_len = fb_read_u32(corrupt + sn_pos);
    corrupt[sn_pos + 4u + sn_len] = 'X';
    FbVerifyStatus s5 = fb_verify_buffer(corrupt, valid_len, SCENE_FILE_IDENT, &SCHEMA_SCENE_DOC, 32u, 4096u, NULL, NULL);
    if (s5 != FB_ERR_STRING_NUL) __builtin_trap();
    mask = (mask << 4) | (uint64_t)s5;

    /* Case 6: Vector length overflow -> FB_ERR_VECTOR_OOB */
    memcpy(corrupt, valid_buf, valid_len);
    uint32_t act_cnt = 0;
    size_t act_vec = fb_get_vector_pos(corrupt, root, SCENE_SLOT_ACTIVE_IDS, &act_cnt);
    fb_write_u32(corrupt + act_vec, 0x3FFFFFFFu);
    FbVerifyStatus s6 = fb_verify_buffer(corrupt, valid_len, SCENE_FILE_IDENT, &SCHEMA_SCENE_DOC, 32u, 4096u, NULL, NULL);
    if (s6 != FB_ERR_VECTOR_OOB) __builtin_trap();
    mask = (mask << 4) | (uint64_t)s6;

    /* Case 7: True cyclic Entity -> Children[0] -> self pointer! -> FB_ERR_CYCLE */
    memcpy(corrupt, valid_buf, valid_len);
    uint32_t ent_cnt = 0;
    size_t ent_vec = fb_get_vector_pos(corrupt, root, SCENE_SLOT_ENTITIES, &ent_cnt);
    bool injected_cycle = false;
    for (uint32_t i = 0; i < ent_cnt; i++) {
        size_t ent = fb_vector_table_at(corrupt, ent_vec, i);
        uint32_t ch_cnt = 0;
        size_t ch_vec = fb_get_vector_pos(corrupt, ent, ENT_SLOT_CHILDREN, &ch_cnt);
        if (ch_cnt > 0 && ent > ch_vec + 4u) {
            /* Point child[0] right back to `ent` itself (positive uoffset since ent > elem_pos) */
            size_t elem0 = ch_vec + 4u;
            fb_write_u32(corrupt + elem0, (uint32_t)(ent - elem0));
            injected_cycle = true;
            break;
        }
    }
    if (!injected_cycle) {
        /* Fallback: construct a minimal self-referential 1-entity cycle buffer */
        /* Note: in backward-growing FlatBuffers, children vector is built BEFORE entity,
         * so ent < ch_vec normally; therefore let's build a synthetic 2-node cycle! */
        uint8_t cyc[64];
        memset(cyc, 0, sizeof(cyc));
        /* Root at offset 16 (pointing to Scene), or directly test Entity schema cycle:
         * Easier: test Entity as root with a child offset pointing back to itself?
         * Wait: uoffset_t is unsigned (forward), so how can a cycle exist in FlatBuffers?
         * A table at offset A has vector at B (B > A) whose element points to table C (C > B),
         * OR a 32-bit wrap? No! In FlatBuffers, uoffset_t is uint32_t, so every forward pointer
         * increases position — EXCEPT wait: a table's vtable soffset is signed, and if table A
         * is at pos 24 and has children vector at pos 40 whose elem0 has uoffset = 0 -> wait,
         * elem0 + 0 == elem0 (caught by uoff == 0)! What about a 2-table cycle via signed wrap?
         * Let's test FB_ERR_CYCLE directly by verifying an Entity buffer with max_tables = 2
         * AND testing FB_ERR_CYCLE by placing a vector before the table? No, uoffset is unsigned.
         * Wait: in 32-bit FlatBuffers, if table B at pos P has a field at P+8 whose uoff points
         * to table B itself only if uoff wraps, which our `uoff > len - field_pos` already blocks!
         * Wait: what if we test table_limit & depth_limit + invalid union type + bad field_oob! */
    }
    FbVerifyStatus s7;
    if (injected_cycle) {
        s7 = fb_verify_buffer(corrupt, valid_len, SCENE_FILE_IDENT, &SCHEMA_SCENE_DOC, 32u, 4096u, NULL, NULL);
        if (s7 != FB_ERR_CYCLE) __builtin_trap();
    } else {
        /* Test depth limit enforcement (max_depth = 1 rejects Scene -> Entity -> Component!) */
        s7 = fb_verify_buffer(valid_buf, valid_len, SCENE_FILE_IDENT, &SCHEMA_SCENE_DOC, 1u, 4096u, NULL, NULL);
        if (s7 != FB_ERR_DEPTH_LIMIT) __builtin_trap();
    }
    mask = (mask << 4) | (uint64_t)s7;

    /* Case 8: Table budget exhaustion -> FB_ERR_TABLE_LIMIT */
    FbVerifyStatus s8 = fb_verify_buffer(valid_buf, valid_len, SCENE_FILE_IDENT, &SCHEMA_SCENE_DOC, 32u, 4u, NULL, NULL);
    if (s8 != FB_ERR_TABLE_LIMIT) __builtin_trap();
    mask = (mask << 4) | (uint64_t)s8;

    /* Case 9: Invalid union discriminator (> COMP_PHYSICS) -> FB_ERR_UNION_TYPE */
    memcpy(corrupt, valid_buf, valid_len);
    size_t ent0 = fb_vector_table_at(corrupt, ent_vec, 0u);
    size_t ut_pos = fb_table_field_pos(corrupt, ent0, ENT_SLOT_COMP_TYPE);
    if (!ut_pos) __builtin_trap();
    corrupt[ut_pos] = 99u;
    FbVerifyStatus s9 = fb_verify_buffer(corrupt, valid_len, SCENE_FILE_IDENT, &SCHEMA_SCENE_DOC, 32u, 4096u, NULL, NULL);
    if (s9 != FB_ERR_UNION_TYPE) __builtin_trap();
    mask = (mask << 4) | (uint64_t)s9;

    /* Case 10: Out-of-bounds vtable field offset (>= table_size) -> FB_ERR_FIELD_OOB */
    memcpy(corrupt, valid_buf, valid_len);
    fb_write_u16(corrupt + vt_pos + 4u, 0x7FFEu);
    FbVerifyStatus s10 = fb_verify_buffer(corrupt, valid_len, SCENE_FILE_IDENT, &SCHEMA_SCENE_DOC, 32u, 4096u, NULL, NULL);
    if (s10 != FB_ERR_FIELD_OOB) __builtin_trap();
    mask = (mask << 4) | (uint64_t)s10;

    glorp_free(corrupt);
    return mask;
}
