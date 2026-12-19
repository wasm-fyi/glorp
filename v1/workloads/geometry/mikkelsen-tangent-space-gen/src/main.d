module main;

import mikktspace;

extern (C) @nogc nothrow void* memset(void* dst, int c, size_t n) {
    ubyte* p = cast(ubyte*)dst;
    ubyte b = cast(ubyte)c;
    for (size_t i = 0; i < n; i++) {
        p[i] = b;
    }
    return dst;
}

extern (C) @nogc nothrow void* memcpy(void* dst, const(void)* src, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    const(ubyte)* s = cast(const(ubyte)*)src;
    for (size_t i = 0; i < n; i++) {
        d[i] = s[i];
    }
    return dst;
}

extern (C) @nogc nothrow ulong benchmark() {
    ulong acc = 14695981039346656037UL;

    // 1. UV Sphere with polar cap triangles and longitudinal UV seam
    int t1 = buildUvSphereMesh(18, 32);
    MeshStats s1 = runMikkTSpace(t1);
    if (s1.orthoChecksPassed != s1.numCorners) return 0xDEAD0001UL;
    acc ^= s1.checksum;               acc *= 1099511628211UL;
    acc ^= cast(ulong)s1.numGroups;   acc *= 1099511628211UL;
    acc ^= cast(ulong)s1.sharedEdges; acc *= 1099511628211UL;

    // 2. Twisted Torus with mirrored UV island seam (splits equivalence groups by sign)
    int t2 = buildTwistedTorusMesh(24, 20, 2.5f, 0.85f);
    MeshStats s2 = runMikkTSpace(t2);
    if (s2.orthoChecksPassed != s2.numCorners) return 0xDEAD0002UL;
    acc ^= s2.checksum;               acc *= 1099511628211UL;
    acc ^= cast(ulong)s2.numGroups;   acc *= 1099511628211UL;
    acc ^= cast(ulong)s2.sharedEdges; acc *= 1099511628211UL;

    // 3. Displaced Terrain Heightfield Grid
    int t3 = buildTerrainGridMesh(20, 20);
    MeshStats s3 = runMikkTSpace(t3);
    if (s3.orthoChecksPassed != s3.numCorners) return 0xDEAD0003UL;
    acc ^= s3.checksum;               acc *= 1099511628211UL;
    acc ^= cast(ulong)s3.numGroups;   acc *= 1099511628211UL;
    acc ^= cast(ulong)s3.sharedEdges; acc *= 1099511628211UL;

    return acc;
}
