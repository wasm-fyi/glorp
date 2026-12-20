module main;

import math3d;
import scene;
import bvh;
import packet_tracer;

extern(C) @nogc nothrow:

private ulong fnv1aU64(ulong h, ulong v) {
    h ^= v;
    h *= 1099511628211UL;
    return h;
}

private ulong fnv1aBytes(ulong h, const(ubyte)* p, size_t n) {
    for (size_t i = 0; i < n; i++) {
        h ^= cast(ulong)p[i];
        h *= 1099511628211UL;
    }
    return h;
}

private struct ProbeResult {
    bool ok;
    ulong digest;
}

private alias ProbeFn = ProbeResult function(const ref Scene, const ref BVH, const ref RenderOutput);

private ProbeResult probePacketCoherence(const ref Scene sc, const ref BVH bvh, const ref RenderOutput ro) {
    ulong h = 14695981039346656037UL;
    h = fnv1aU64(h, sc.triCount);
    h = fnv1aU64(h, bvh.nodeCount);
    h = fnv1aU64(h, ro.packetBoxTests);
    h = fnv1aU64(h, ro.packetTriTests);

    // Verify 4-ray SIMD packet traversal tests far fewer boxes than scalar brute-force
    ulong scalarBrute = cast(ulong)(ro.width * ro.height) * cast(ulong)sc.triCount;
    bool ok = sc.triCount > 800 &&
              bvh.nodeCount > 200 &&
              ro.packetTriTests * 8 < scalarBrute;
    return ProbeResult(ok, h);
}

private ProbeResult probeImageCoverage(const ref Scene sc, const ref BVH bvh, const ref RenderOutput ro) {
    ulong h = 0xCBF29CE484222325UL;
    h = fnv1aU64(h, ro.primaryHits);
    h = fnv1aU64(h, ro.shadowHits);

    uint pixels = ro.width * ro.height;
    ulong luma = 0;
    for (uint i = 0; i < pixels * 3; i++) {
        luma += ro.rgb[i];
    }
    h = fnv1aU64(h, luma);

    // Exercise sign-extension (byte -> int) + saturating float-to-int
    byte tag = cast(byte)(cast(int)(ro.primaryHits % 200u) - 100);
    h = fnv1aU64(h, cast(ulong)cast(long)cast(int)tag);

    bool ok = ro.primaryHits > pixels / 3 && ro.shadowHits > 100 && luma > 100000;
    return ProbeResult(ok, h);
}

ulong benchmark() {
    glorp_heap_reset();

    Scene sc = buildScene();
    BVH bvh = buildBvh(sc);
    RenderOutput ro = renderPacketScene(sc, bvh, 96, 96);

    ProbeFn[2] probes = [&probePacketCoherence, &probeImageCoverage];
    ulong acc = 14695981039346656037UL;
    for (int i = 0; i < 2; i++) {
        ProbeResult pr = probes[i](sc, bvh, ro);
        if (!pr.ok) return 0xDEAD0001UL + cast(ulong)i;
        acc = fnv1aU64(acc, pr.digest);
    }

    acc = fnv1aBytes(acc, ro.rgb, ro.width * ro.height * 3);
    return acc;
}
