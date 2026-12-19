module main;

import arena;
import mesh;
import heat_method;

extern(C) ulong benchmark() @nogc nothrow {
    Arena a;
    ulong[3] mesh_hashes;

    // 1. Level-4 Subdivided Bumpy Icosphere (2562 vertices, 5120 faces)
    {
        a.reset();
        Mesh m = generateBumpyIcosphere(&a, 4);
        uint[1] q0 = [0];
        uint[4] q1 = [0, 3, 7, 11];
        auto r = runHeatMethodOnMesh(&a, &m, q0[], q1[], 1.0, 0x4EA7_0001_5F3E_0001UL);
        if (!r.ok) return 0xDEAD_3001UL;
        // Geodesic diameter on bumpy unit sphere should be close to pi (~3.14)
        if (r.max_dist_q0 < 2.2 || r.max_dist_q0 > 4.2) return 0xDEAD_3002UL;
        mesh_hashes[0] = r.field_hash;
    }

    // 2. Deformed Genus-1 Torus (40 x 36 = 1440 vertices, 2880 faces)
    {
        a.reset();
        Mesh m = generateDeformedTorus(&a, 40, 36);
        uint[1] q0 = [18];
        uint[3] q1 = [18, 480, 960];
        auto r = runHeatMethodOnMesh(&a, &m, q0[], q1[], 1.0, 0x4EA7_0002_7080_0002UL);
        if (!r.ok) return 0xDEAD_3003UL;
        if (r.max_dist_q0 < 3.0 || r.max_dist_q0 > 8.0) return 0xDEAD_3004UL;
        mesh_hashes[1] = r.field_hash;
    }

    // 3. Open-Boundary Multi-Peak Terrain Patch (36 x 36 = 1296 vertices, 2450 faces)
    {
        a.reset();
        Mesh m = generateTerrainPatch(&a, 36);
        uint[1] q0 = [18 * 36 + 18]; // center peak vertex
        uint[4] q1 = [0, 35, 35 * 36, 35 * 36 + 35]; // 4 corner sources (Voronoi geodesic)
        auto r = runHeatMethodOnMesh(&a, &m, q0[], q1[], 1.0, 0x4EA7_0003_7E88_0003UL);
        if (!r.ok) return 0xDEAD_3005UL;
        if (r.max_dist_q0 < 1.5 || r.max_dist_q0 > 4.5) return 0xDEAD_3006UL;
        mesh_hashes[2] = r.field_hash;
    }

    return XXH64(mesh_hashes.ptr, mesh_hashes.sizeof, 0xC8A4_3E0D_2026_0003UL);
}
