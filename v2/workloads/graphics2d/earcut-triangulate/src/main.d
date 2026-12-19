module main;

import core.simd;
import earcut;
import scenes;

@nogc nothrow:

__gshared EarcutState g_ec = void;
__gshared PolyScene g_sc = void;

pragma(inline, true)
ulong fnv1a64(ulong h, ulong v) {
    h ^= v;
    h *= 1099511628211UL;
    return h;
}

pragma(inline, true)
double absd(double x) {
    return x < 0.0 ? -x : x;
}

extern(C) ulong benchmark() {
    ulong h = 14695981039346656037UL;

    for (int scIdx = 0; scIdx < 24; ++scIdx) {
        buildScene(&g_sc, scIdx);
        g_ec.triangulate(g_sc.pts.ptr, g_sc.ringStarts.ptr, g_sc.ringCounts.ptr, g_sc.numRings);

        size_t numTris = g_ec.indexCount / 3;
        if (numTris == 0) return 0xDEAD0001UL | cast(ulong)scIdx;

        // Compute triangle areas & centroids via SIMD128 double2 + FNV-1a checksum
        double totalTriArea = 0.0;
        double2 sumCentroid = [0.0, 0.0];
        double2 third = [1.0 / 3.0, 1.0 / 3.0];

        for (size_t t = 0; t < numTris; ++t) {
            uint i0 = g_ec.indices[t * 3 + 0];
            uint i1 = g_ec.indices[t * 3 + 1];
            uint i2 = g_ec.indices[t * 3 + 2];

            double2 p0 = void; p0[0] = g_sc.pts[i0].x; p0[1] = g_sc.pts[i0].y;
            double2 p1 = void; p1[0] = g_sc.pts[i1].x; p1[1] = g_sc.pts[i1].y;
            double2 p2 = void; p2[0] = g_sc.pts[i2].x; p2[1] = g_sc.pts[i2].y;

            double2 d1 = p1 - p0;
            double2 d2 = p2 - p0;
            double area = 0.5 * absd(d1[0] * d2[1] - d1[1] * d2[0]);
            totalTriArea += area;
            sumCentroid = sumCentroid + (p0 + p1 + p2) * third;

            ulong packedIdx = (cast(ulong)i0) | (cast(ulong)i1 << 16) | (cast(ulong)i2 << 32);
            h = fnv1a64(h, packedIdx);
        }

        // Verify area conservation against expected polygon-with-holes area
        double areaErr = absd(totalTriArea - g_sc.expectedArea);
        if (areaErr > 1e-3 * g_sc.expectedArea) {
            return 0xDEAD1000UL | cast(ulong)scIdx;
        }

        // Quantize using float4 saturating float-to-int
        float4 qf = void;
        qf[0] = cast(float)(totalTriArea * 16.0);
        qf[1] = cast(float)(sumCentroid[0] * 4.0);
        qf[2] = cast(float)(sumCentroid[1] * 4.0);
        qf[3] = cast(float)numTris;
        foreach (lane; 0 .. 4) {
            float v = qf[lane];
            if (v > 2147483000.0f) v = 2147483000.0f;
            if (v < -2147483000.0f) v = -2147483000.0f;
            int qi = cast(int) v;
            h = fnv1a64(h, cast(uint) qi);
        }
    }

    return h;
}
