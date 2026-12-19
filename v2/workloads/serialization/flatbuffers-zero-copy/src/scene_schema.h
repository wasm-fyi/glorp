#ifndef GLORP_SCENE_SCHEMA_H
#define GLORP_SCENE_SCHEMA_H

#include "fb_types.h"
#include "fb_builder.h"
#include "fb_verifier.h"
#include "fb_reader.h"

/* Inline FlatBuffers structs (strictly aligned, little-endian) */
typedef struct SceneVec3 {
    float x, y, z;
} SceneVec3; /* 12 B, align 4 */

typedef struct SceneQuat {
    float x, y, z, w;
} SceneQuat; /* 16 B, align 4 */

typedef struct SceneTransform {
    SceneVec3 pos;
    SceneQuat rot;
    SceneVec3 scale;
} SceneTransform; /* 40 B, align 4 */

typedef struct SceneBounds {
    SceneVec3 min_pt;
    SceneVec3 max_pt;
} SceneBounds; /* 24 B, align 4 */

/* Component union discriminator */
enum {
    COMP_NONE = 0,
    COMP_MESH = 1,
    COMP_LIGHT = 2,
    COMP_PHYSICS = 3
};

/* Slot constants for tables */
enum {
    MAT_SLOT_ID = 0,
    MAT_SLOT_NAME = 1,
    MAT_SLOT_ALBEDO = 2,
    MAT_SLOT_ROUGHNESS = 3,
    MAT_SLOT_METALLIC = 4,
    MAT_SLOT_FLAGS = 5
};

enum {
    MESH_SLOT_MATERIAL = 0,
    MESH_SLOT_VERTICES = 1,
    MESH_SLOT_INDICES = 2,
    MESH_SLOT_LOD_BIAS = 3,
    MESH_SLOT_BOUNDS = 4,
    MESH_SLOT_WEIGHTS = 5
};

enum {
    LIGHT_SLOT_COLOR = 0,
    LIGHT_SLOT_INTENSITY = 1,
    LIGHT_SLOT_RANGE = 2,
    LIGHT_SLOT_SPOT_ANGLE = 3,
    LIGHT_SLOT_CAST_SHADOWS = 4
};

enum {
    PHYS_SLOT_MASS = 0,
    PHYS_SLOT_FRICTION = 1,
    PHYS_SLOT_RESTITUTION = 2,
    PHYS_SLOT_VELOCITY = 3,
    PHYS_SLOT_COLLISION_MASK = 4
};

enum {
    ENT_SLOT_ID = 0,
    ENT_SLOT_NAME = 1,
    ENT_SLOT_LAYER = 2,
    ENT_SLOT_FLAGS = 3,
    ENT_SLOT_HEALTH = 4,
    ENT_SLOT_SCORE = 5,
    ENT_SLOT_TRANSFORM = 6,
    ENT_SLOT_COMP_TYPE = 7,
    ENT_SLOT_COMP_VAL = 8,
    ENT_SLOT_TAGS = 9,
    ENT_SLOT_CHILDREN = 10,
    ENT_SLOT_MATERIAL = 11
};

enum {
    SCENE_SLOT_NAME = 0,
    SCENE_SLOT_FRAME = 1,
    SCENE_SLOT_TIMESTAMP = 2,
    SCENE_SLOT_GRAVITY = 3,
    SCENE_SLOT_MATERIALS = 4,
    SCENE_SLOT_ENTITIES = 5,
    SCENE_SLOT_ACTIVE_IDS = 6,
    SCENE_SLOT_GLOBAL_TAGS = 7
};

extern const char SCENE_FILE_IDENT[4];
extern const FbTableSchema SCHEMA_SCENE_DOC;

/* Build, verify, query, mutate, and adversarially test a rich SceneDocument FlatBuffer */
uint64_t run_scene_flatbuffer_round(uint64_t seed, uint32_t entity_count, uint32_t material_count);
uint64_t run_adversarial_verifier_suite(const uint8_t *valid_buf, size_t valid_len);

#endif /* GLORP_SCENE_SCHEMA_H */
