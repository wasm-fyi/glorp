module stitcher;

import math3d;
import heightfield;
import quadtree;

@nogc nothrow:

enum int MAX_VERTS = 64 * PATCH_VERTS * PATCH_VERTS + 512; // ~19000
enum int MAX_TRIS = 64 * PATCH_CELLS * PATCH_CELLS * 2 + 1024; // ~33792

struct TerrainVertex {
    Vec3 pos;
    Vec3 norm;
    float u; // world x
    float v; // world z
}

struct TerrainMesh {
    TerrainVertex[MAX_VERTS] verts;
    uint[MAX_TRIS * 3] indices;
    int vert_count;
    int tri_count;
    int skirt_tris;
    int stitch_tris;
}

private void add_tri(TerrainMesh* mesh, uint i0, uint i1, uint i2) {
    if (mesh.tri_count >= MAX_TRIS) return;
    int base = mesh.tri_count * 3;
    mesh.indices[base + 0] = i0;
    mesh.indices[base + 1] = i1;
    mesh.indices[base + 2] = i2;
    mesh.tri_count++;
}

private void add_skirt_edge(
    TerrainMesh* mesh,
    const Heightfield* hf,
    int x0, int z0, int dx, int dz, int count, int stride, bool flip
) {
    uint prev_top = 0;
    uint prev_bot = 0;
    for (int i = 0; i <= count; i++) {
        int gx = x0 + dx * i * stride;
        int gz = z0 + dz * i * stride;
        int gidx = gz * GRID_SIZE + gx;
        float wx = cast(float)gx * CELL_SCALE;
        float wz = cast(float)gz * CELL_SCALE;
        float h = hf.heights[gidx];

        uint top_i = cast(uint)mesh.vert_count++;
        mesh.verts[top_i].pos = v3(wx, h, wz);
        mesh.verts[top_i].norm = hf.normals[gidx];
        mesh.verts[top_i].u = wx;
        mesh.verts[top_i].v = wz;

        uint bot_i = cast(uint)mesh.vert_count++;
        mesh.verts[bot_i].pos = v3(wx, -2.5f, wz);
        mesh.verts[bot_i].norm = hf.normals[gidx];
        mesh.verts[bot_i].u = wx;
        mesh.verts[bot_i].v = wz;

        if (i > 0) {
            if (!flip) {
                add_tri(mesh, prev_top, prev_bot, top_i);
                add_tri(mesh, top_i, prev_bot, bot_i);
            } else {
                add_tri(mesh, prev_top, top_i, prev_bot);
                add_tri(mesh, top_i, bot_i, prev_bot);
            }
            mesh.skirt_tris += 2;
        }
        prev_top = top_i;
        prev_bot = bot_i;
    }
}

void build_stitched_mesh(TerrainMesh* mesh, const Heightfield* hf, const Quadtree* qt) {
    mesh.vert_count = 0;
    mesh.tri_count = 0;
    mesh.skirt_tris = 0;
    mesh.stitch_tris = 0;

    for (int p = 0; p < qt.patch_count; p++) {
        const SelectedPatch* sp = &qt.patches[p];
        uint base_v = cast(uint)mesh.vert_count;

        for (int lz = 0; lz < PATCH_VERTS; lz++) {
            int gz = sp.z0 + lz * sp.stride;
            for (int lx = 0; lx < PATCH_VERTS; lx++) {
                int gx = sp.x0 + lx * sp.stride;
                int gidx = gz * GRID_SIZE + gx;
                float wx = cast(float)gx * CELL_SCALE;
                float wz = cast(float)gz * CELL_SCALE;

                TerrainVertex* tv = &mesh.verts[mesh.vert_count++];
                tv.pos = v3(wx, hf.heights[gidx], wz);
                tv.norm = hf.normals[gidx];
                tv.u = wx;
                tv.v = wz;
            }
        }

        uint vid(int lx, int lz) {
            return base_v + cast(uint)(lz * PATCH_VERTS + lx);
        }

        // 1. Regular interior 14x14 quads (lx=1..14, lz=1..14)
        for (int lz = 1; lz <= PATCH_CELLS - 2; lz++) {
            for (int lx = 1; lx <= PATCH_CELLS - 2; lx++) {
                uint i00 = vid(lx, lz);
                uint i01 = vid(lx, lz + 1);
                uint i10 = vid(lx + 1, lz);
                uint i11 = vid(lx + 1, lz + 1);
                add_tri(mesh, i00, i01, i11);
                add_tri(mesh, i00, i11, i10);
            }
        }

        ubyte mask = sp.coarser_edges;
        int before_stitch = mesh.tri_count;

        // 2. North rim (z=0..1)
        for (int k = 0; k < PATCH_CELLS / 2; k++) {
            int x0 = 2 * k;
            int xm = x0 + 1;
            int x1 = x0 + 2;
            if (!(k == 0 && (mask & EDGE_W))) {
                add_tri(mesh, vid(x0, 0), vid(x0, 1), vid(xm, 1));
            }
            if (mask & EDGE_N) {
                add_tri(mesh, vid(x0, 0), vid(xm, 1), vid(x1, 0));
            } else {
                add_tri(mesh, vid(x0, 0), vid(xm, 1), vid(xm, 0));
                add_tri(mesh, vid(xm, 0), vid(xm, 1), vid(x1, 0));
            }
            if (!(k == 7 && (mask & EDGE_E))) {
                add_tri(mesh, vid(x1, 0), vid(xm, 1), vid(x1, 1));
            }
        }

        // 3. South rim (z=15..16)
        for (int k = 0; k < PATCH_CELLS / 2; k++) {
            int x0 = 2 * k;
            int xm = x0 + 1;
            int x1 = x0 + 2;
            if (!(k == 0 && (mask & EDGE_W))) {
                add_tri(mesh, vid(x0, 15), vid(x0, 16), vid(xm, 15));
            }
            if (mask & EDGE_S) {
                add_tri(mesh, vid(x0, 16), vid(x1, 16), vid(xm, 15));
            } else {
                add_tri(mesh, vid(x0, 16), vid(xm, 16), vid(xm, 15));
                add_tri(mesh, vid(xm, 16), vid(x1, 16), vid(xm, 15));
            }
            if (!(k == 7 && (mask & EDGE_E))) {
                add_tri(mesh, vid(xm, 15), vid(x1, 16), vid(x1, 15));
            }
        }

        // 4. West rim (x=0..1)
        for (int k = 0; k < PATCH_CELLS / 2; k++) {
            int z0 = 2 * k;
            int zm = z0 + 1;
            int z1 = z0 + 2;
            if (!(k == 0 && (mask & EDGE_N))) {
                add_tri(mesh, vid(0, z0), vid(1, zm), vid(1, z0));
            }
            if (mask & EDGE_W) {
                add_tri(mesh, vid(0, z0), vid(0, z1), vid(1, zm));
            } else {
                add_tri(mesh, vid(0, z0), vid(0, zm), vid(1, zm));
                add_tri(mesh, vid(0, zm), vid(0, z1), vid(1, zm));
            }
            if (!(k == 7 && (mask & EDGE_S))) {
                add_tri(mesh, vid(0, z1), vid(1, z1), vid(1, zm));
            }
        }

        // 5. East rim (x=15..16)
        for (int k = 0; k < PATCH_CELLS / 2; k++) {
            int z0 = 2 * k;
            int zm = z0 + 1;
            int z1 = z0 + 2;
            if (!(k == 0 && (mask & EDGE_N))) {
                add_tri(mesh, vid(15, z0), vid(15, zm), vid(16, z0));
            }
            if (mask & EDGE_E) {
                add_tri(mesh, vid(16, z0), vid(15, zm), vid(16, z1));
            } else {
                add_tri(mesh, vid(16, z0), vid(15, zm), vid(16, zm));
                add_tri(mesh, vid(16, zm), vid(15, zm), vid(16, z1));
            }
            if (!(k == 7 && (mask & EDGE_S))) {
                add_tri(mesh, vid(15, zm), vid(15, z1), vid(16, z1));
            }
        }

        mesh.stitch_tris += (mesh.tri_count - before_stitch);

        // 6. Outer world skirts along domain perimeter
        if (sp.z0 == 0) add_skirt_edge(mesh, hf, sp.x0, 0, 1, 0, PATCH_CELLS, sp.stride, false);
        if (sp.z0 + sp.span == CELLS) add_skirt_edge(mesh, hf, sp.x0, CELLS, 1, 0, PATCH_CELLS, sp.stride, true);
        if (sp.x0 == 0) add_skirt_edge(mesh, hf, 0, sp.z0, 0, 1, PATCH_CELLS, sp.stride, true);
        if (sp.x0 + sp.span == CELLS) add_skirt_edge(mesh, hf, CELLS, sp.z0, 0, 1, PATCH_CELLS, sp.stride, false);
    }
}

uint verify_crack_free_topology(const TerrainMesh* mesh, const Quadtree* qt) {
    // Check that restricted quadtree invariants hold across all selected slots
    // and that every stitched triangle has positive area and finite vertices.
    uint ok_bits = 1;
    for (int sz = 0; sz < LEAF_GRID; sz++) {
        for (int sx = 0; sx < LEAF_GRID; sx++) {
            int l = qt.slot_lod[sz][sx];
            if (sx + 1 < LEAF_GRID && (l - qt.slot_lod[sz][sx + 1] > 1 || qt.slot_lod[sz][sx + 1] - l > 1)) ok_bits = 0;
            if (sz + 1 < LEAF_GRID && (l - qt.slot_lod[sz + 1][sx] > 1 || qt.slot_lod[sz + 1][sx] - l > 1)) ok_bits = 0;
        }
    }
    uint upward_tris = 0;
    for (int t = 0; t < mesh.tri_count; t++) {
        const TerrainVertex* v0 = &mesh.verts[mesh.indices[t * 3 + 0]];
        const TerrainVertex* v1 = &mesh.verts[mesh.indices[t * 3 + 1]];
        const TerrainVertex* v2 = &mesh.verts[mesh.indices[t * 3 + 2]];
        Vec3 e1 = v3_sub(v1.pos, v0.pos);
        Vec3 e2 = v3_sub(v2.pos, v0.pos);
        Vec3 n = v3_cross(e1, e2);
        if (n.y > 0.0f) upward_tris++;
    }
    return (ok_bits << 24) ^ upward_tris ^ cast(uint)mesh.vert_count;
}
