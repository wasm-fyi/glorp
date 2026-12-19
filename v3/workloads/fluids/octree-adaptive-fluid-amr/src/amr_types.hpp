#ifndef AMR_TYPES_HPP
#define AMR_TYPES_HPP

#include <stdint.h>
#include <stddef.h>
#include <math.h>
#include "glorp_shim.h"

namespace amr {

inline float clampf(float v, float lo, float hi) {
    return v < lo ? lo : (v > hi ? hi : v);
}

inline float minf(float a, float b) { return a < b ? a : b; }
inline float maxf(float a, float b) { return a > b ? a : b; }
inline float lerpf(float a, float b, float t) { return a + (b - a) * t; }

struct Vec3 {
    float x, y, z;
    Vec3() : x(0.0f), y(0.0f), z(0.0f) {}
    Vec3(float x_, float y_, float z_) : x(x_), y(y_), z(z_) {}
    Vec3 operator+(const Vec3& o) const { return Vec3(x + o.x, y + o.y, z + o.z); }
    Vec3 operator-(const Vec3& o) const { return Vec3(x - o.x, y - o.y, z - o.z); }
    Vec3 operator*(float s) const { return Vec3(x * s, y * s, z * s); }
    float dot(const Vec3& o) const { return x * o.x + y * o.y + z * o.z; }
    float len2() const { return x * x + y * y + z * z; }
    float len() const { return sqrtf(len2()); }
};

static constexpr uint32_t MAX_DEPTH = 5;           // Effective 32^3 finest resolution
static constexpr uint32_t FINE_RES = 1u << MAX_DEPTH; // 32
static constexpr uint32_t MIN_DEPTH = 2;           // Minimum coarse resolution 4^3
static constexpr uint32_t MAX_NODES = 24000;
static constexpr uint32_t MAX_LEAVES = 18000;
static constexpr uint32_t MAX_FACES = 72000;
static constexpr uint32_t MAX_CSR_NNZ = 160000;

enum FaceAxis : uint8_t {
    AXIS_X = 0,
    AXIS_Y = 1,
    AXIS_Z = 2
};

// Packed octree node in linear memory (mirrored into WasmGC octree runtime)
struct OctNode {
    int32_t parent;
    int32_t children[8]; // -1 if leaf
    uint16_t ix, iy, iz; // Integer coordinates at node's level (0 .. (1<<level)-1)
    uint8_t level;
    uint8_t is_leaf;
    int32_t leaf_idx;    // Index into leaf array if is_leaf != 0, else -1
    float cx, cy, cz;    // Cell center in [0, 1]^3
    float h;             // Cell edge length = 1.0f / (1 << level)
};

// Active face connecting two adjacent leaf cells (equal-level or 2:1 T-junction)
struct AmrFace {
    int32_t cell_a;      // Leaf index on minus side (or fine side)
    int32_t cell_b;      // Leaf index on plus side (or coarse side), -1 if domain boundary
    float area;          // Face area h_min^2
    float conductance;   // Symmetric Losasso-Gibou Poisson conductance g_f
    float vel_n;         // Normal face velocity u_f (from a -> b)
    float fx, fy, fz;    // Face center coordinates
    uint8_t axis;        // 0=X, 1=Y, 2=Z
    uint8_t is_tjunction;// 1 if level(a) != level(b)
    uint8_t is_boundary; // 1 if domain/solid wall
    uint8_t dir_sign;    // +1 if b is on +axis side of a, -1 if -axis side
};

// Leaf simulation state (SoA layout for SIMD vectorization & WasmGC marshaling)
struct AmrLeafState {
    uint32_t count;
    int32_t* node_idx;   // Back-pointer to OctNode
    float* cx;
    float* cy;
    float* cz;
    float* h;
    uint8_t* level;
    uint8_t* cell_type;  // 0 = AIR, 1 = LIQUID, 2 = SOLID
    float* phi;          // Liquid level-set (<0 inside liquid, >0 air)
    float* phi_solid;    // Solid obstacle signed distance (<0 inside solid)
    float* phi_next;
    float* u;            // Cell-centered velocity X
    float* v;            // Cell-centered velocity Y
    float* w;            // Cell-centered velocity Z
    float* u_next;
    float* v_next;
    float* w_next;
    float* div;          // Velocity divergence (RHS of Poisson system)
    float* pressure;     // Solved pressure p
    float* diag;         // Symmetric matrix diagonal A_ii
};

// Symmetric CSR matrix for Losasso-Gibou T-junction Poisson system A * p = b
struct CsrMatrix {
    uint32_t n;
    uint32_t nnz;
    uint32_t* row_ptr;   // length n + 1
    int32_t* col_idx;    // length nnz
    float* values;       // length nnz (strictly symmetric off-diagonals + diag)
    float* inv_diag;     // Jacobi preconditioner 1 / A_ii
};

// Packed descriptor passed to WasmGC octree runtime (32 bytes per node)
struct alignas(4) GcNodeDesc {
    int32_t parent;
    int32_t leaf_idx;
    uint32_t level;
    uint32_t octant;     // Child slot 0..7 in parent
    float phi;
    float pressure;
    float div;
    float diag;
};

// Packed T-junction / equal face edge passed to WasmGC runtime (16 bytes per edge)
struct alignas(4) GcEdgeDesc {
    int32_t a;
    int32_t b;
    float weight;
    uint32_t flags;      // bit 0: is_tjunction
};

struct SimDiagnostics {
    uint32_t total_nodes;
    uint32_t total_leaves;
    uint32_t liquid_leaves;
    uint32_t tjunction_faces;
    uint32_t total_pcg_iters;
    float max_divergence;
    float total_kinetic_energy;
    uint64_t gc_tree_hash;
};

} // namespace amr

// Imported WasmGC octree runtime functions (linked via wasm-merge, zero host imports in final out.wasm)
extern "C" {
    // Builds WasmGC octree structs/arrays from linear memory descriptors, runs tail-recursive
    // typed-function-reference traversal & T-junction Gauss-Seidel pre-smoothing, returns hash.
    uint64_t gc_octree_build_and_smooth(
        const amr::GcNodeDesc* nodes,
        uint32_t node_count,
        const amr::GcEdgeDesc* edges,
        uint32_t edge_count,
        float* pressure_io,
        uint32_t leaf_count,
        uint32_t smooth_iters,
        uint32_t seed
    ) __attribute__((import_module("gc_oct"), import_name("build_and_smooth")));

    // Batch point-location query through the live WasmGC octree using tail-recursive descent
    // (`return_call`) and typed-function-reference interpolation (`call_ref`).
    uint32_t gc_octree_locate_batch(
        const float* query_xyz,
        uint32_t query_count,
        int32_t* out_leaf_ids
    ) __attribute__((import_module("gc_oct"), import_name("locate_batch")));
}

#endif // AMR_TYPES_HPP
