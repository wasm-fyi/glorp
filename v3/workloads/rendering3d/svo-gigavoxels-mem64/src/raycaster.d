module raycaster;

import math_pure;
import voxel_scene;
import svdag;

@nogc nothrow:

struct RayHit {
    bool hit;
    float t;
    Vec3 normal;
    ubyte material;
    uint steps;
}

struct StackFrame {
    uint dagId;
    int x0, y0, z0;
    int size;
    float tMin;
    float tMax;
}

// Fast slab ray-box intersection returning (tEntry, tExit) and entry face axis (0,1,2)
private bool intersectBox(Vec3 ro, Vec3 invDir, float bx0, float by0, float bz0, float size,
                          out float t0, out float t1, out int hitAxis) {
    float bx1 = bx0 + size;
    float by1 = by0 + size;
    float bz1 = bz0 + size;

    float tx1 = (bx0 - ro.x) * invDir.x;
    float tx2 = (bx1 - ro.x) * invDir.x;
    float tminX = minF(tx1, tx2);
    float tmaxX = maxF(tx1, tx2);

    float ty1 = (by0 - ro.y) * invDir.y;
    float ty2 = (by1 - ro.y) * invDir.y;
    float tminY = minF(ty1, ty2);
    float tmaxY = maxF(ty1, ty2);

    float tz1 = (bz0 - ro.z) * invDir.z;
    float tz2 = (bz1 - ro.z) * invDir.z;
    float tminZ = minF(tz1, tz2);
    float tmaxZ = maxF(tz1, tz2);

    t0 = tminX;
    hitAxis = 0;
    if (tminY > t0) { t0 = tminY; hitAxis = 1; }
    if (tminZ > t0) { t0 = tminZ; hitAxis = 2; }

    t1 = minF(tmaxX, minF(tmaxY, tmaxZ));
    return t1 >= maxF(t0, 0.0f);
}

// Iterative front-to-back SVDAG ray traversal (ordered by octant sign bits)
RayHit traceSvdag(const DagEngine* eng, Vec3 ro, Vec3 rd, float maxDist) {
    RayHit res;
    res.hit = false;
    res.t = maxDist;
    res.normal = Vec3(0.0f, 1.0f, 0.0f);
    res.material = MAT_EMPTY;
    res.steps = 0;

    if (eng.rootDagId == uint.max) return res;

    Vec3 invDir = Vec3(
        absF(rd.x) > 1e-8f ? (1.0f / rd.x) : 1e8f,
        absF(rd.y) > 1e-8f ? (1.0f / rd.y) : 1e8f,
        absF(rd.z) > 1e-8f ? (1.0f / rd.z) : 1e8f
    );

    float rootT0, rootT1;
    int rootAxis;
    if (!intersectBox(ro, invDir, 0.0f, 0.0f, 0.0f, cast(float)VOXEL_DIM, rootT0, rootT1, rootAxis)) {
        return res;
    }

    uint dirOrder = (rd.x < 0.0f ? 1u : 0u)
                  | (rd.y < 0.0f ? 2u : 0u)
                  | (rd.z < 0.0f ? 4u : 0u);

    StackFrame[128] stack;
    int sp = 0;
    stack[sp++] = StackFrame(eng.rootDagId, 0, 0, 0, cast(int)VOXEL_DIM, maxF(rootT0, 0.0f), minF(rootT1, maxDist));

    while (sp > 0) {
        StackFrame f = stack[--sp];
        res.steps++;
        if (res.steps > 1024u) break;
        if (f.tMin > res.t) continue;

        const DagNode* node = &eng.dagNodes[f.dagId];
        if ((node.flags & 0x100u) != 0) {
            // Solid leaf / uniform cube hit! Compute exact entry face normal
            float bx0 = cast(float)f.x0;
            float by0 = cast(float)f.y0;
            float bz0 = cast(float)f.z0;
            float t0, t1;
            int axis;
            if (intersectBox(ro, invDir, bx0, by0, bz0, cast(float)f.size, t0, t1, axis)) {
                if (t0 >= 0.0f && t0 < res.t) {
                    res.hit = true;
                    res.t = t0;
                    res.material = cast(ubyte)((node.flags >> 16) & 0xFFu);
                    if (axis == 0) res.normal = Vec3(rd.x > 0.0f ? -1.0f : 1.0f, 0.0f, 0.0f);
                    else if (axis == 1) res.normal = Vec3(0.0f, rd.y > 0.0f ? -1.0f : 1.0f, 0.0f);
                    else res.normal = Vec3(0.0f, 0.0f, rd.z > 0.0f ? -1.0f : 1.0f);
                    return res;
                }
            }
            continue;
        }

        uint childMask = node.flags & 0xFFu;
        int halfSz = f.size >> 1;

        // Collect hit children and push back-to-front onto stack (so front-most is popped first)
        StackFrame[8] hits;
        int nh = 0;

        uint packedIdx = 0;
        for (uint oct = 0; oct < 8; oct++) {
            if ((childMask & (1u << oct)) == 0) continue;
            uint cid = eng.dagChildren[node.childStart + packedIdx];
            packedIdx++;

            int cx = f.x0 + ((oct & 1u) != 0 ? halfSz : 0);
            int cy = f.y0 + ((oct & 2u) != 0 ? halfSz : 0);
            int cz = f.z0 + ((oct & 4u) != 0 ? halfSz : 0);

            float ct0, ct1;
            int caxis;
            if (intersectBox(ro, invDir, cast(float)cx, cast(float)cy, cast(float)cz, cast(float)halfSz, ct0, ct1, caxis)) {
                float cmin = maxF(ct0, f.tMin);
                float cmax = minF(ct1, f.tMax);
                if (cmin <= cmax && cmin < res.t) {
                    hits[nh++] = StackFrame(cid, cx, cy, cz, halfSz, cmin, cmax);
                }
            }
        }

        // Insertion sort hits descending by tMin so closest child is at top of stack
        for (int i = 1; i < nh; i++) {
            StackFrame key = hits[i];
            int j = i - 1;
            while (j >= 0 && hits[j].tMin < key.tMin) {
                hits[j + 1] = hits[j];
                j--;
            }
            hits[j + 1] = key;
        }
        for (int i = 0; i < nh; i++) {
            if (sp < 128) stack[sp++] = hits[i];
        }
    }

    return res;
}

private Vec3 materialAlbedo(ubyte mat) {
    if (mat == MAT_STONE)  return Vec3(0.74f, 0.72f, 0.67f);
    if (mat == MAT_GOLD)   return Vec3(0.95f, 0.76f, 0.25f);
    if (mat == MAT_MOSS)   return Vec3(0.24f, 0.54f, 0.22f);
    if (mat == MAT_BASALT) return Vec3(0.26f, 0.27f, 0.30f);
    if (mat == MAT_GLOW)   return Vec3(0.98f, 0.45f, 0.15f);
    return Vec3(0.0f, 0.0f, 0.0f);
}

struct RenderStats {
    ulong pixelDigest;
    uint primaryHits;
    uint shadowHits;
    uint totalSteps;
}

RenderStats renderFrame(const DagEngine* eng, int width, int height) {
    RenderStats st;
    st.pixelDigest = 0xcbf29ce484222325UL;
    st.primaryHits = 0;
    st.shadowHits = 0;
    st.totalSteps = 0;

    Vec3 camPos = Vec3(140.0f, 390.0f, 110.0f);
    Vec3 target = Vec3(512.0f, 340.0f, 512.0f);
    Vec3 fwd = vNorm(vSub(target, camPos));
    Vec3 right = vNorm(vCross(fwd, Vec3(0.0f, 1.0f, 0.0f)));
    Vec3 up = vCross(right, fwd);
    Vec3 sunDir = vNorm(Vec3(0.55f, 0.78f, -0.30f));

    float aspect = cast(float)width / cast(float)height;
    float fovScale = 0.68f;

    for (int py = 0; py < height; py++) {
        float ndcY = (1.0f - 2.0f * (cast(float)py + 0.5f) / cast(float)height) * fovScale;
        for (int px = 0; px < width; px++) {
            float ndcX = (2.0f * (cast(float)px + 0.5f) / cast(float)width - 1.0f) * aspect * fovScale;
            Vec3 rd = vNorm(vAdd(fwd, vAdd(vScale(right, ndcX), vScale(up, ndcY))));

            RayHit h = traceSvdag(eng, camPos, rd, 2200.0f);
            st.totalSteps += h.steps;

            Vec3 col;
            if (h.hit) {
                st.primaryHits++;
                Vec3 hitPos = vAdd(camPos, vScale(rd, h.t));
                Vec3 shOrig = vAdd(hitPos, vScale(h.normal, 1.25f));
                RayHit sh = traceSvdag(eng, shOrig, sunDir, 900.0f);
                st.totalSteps += sh.steps;
                if (sh.hit) st.shadowHits++;

                float ndl = maxF(0.0f, vDot(h.normal, sunDir));
                float shadowTerm = sh.hit ? 0.18f : 1.0f;
                Vec3 albedo = materialAlbedo(h.material);
                float skyAmb = 0.22f + 0.12f * (h.normal.y * 0.5f + 0.5f);
                float emissive = (h.material == MAT_GLOW) ? 0.85f : 0.0f;

                float light = skyAmb + shadowTerm * ndl * 0.92f + emissive;
                float fog = clampF(h.t / 1800.0f, 0.0f, 0.65f);
                Vec3 sky = Vec3(0.45f, 0.64f, 0.88f);
                col = Vec3(
                    albedo.x * light * (1.0f - fog) + sky.x * fog,
                    albedo.y * light * (1.0f - fog) + sky.y * fog,
                    albedo.z * light * (1.0f - fog) + sky.z * fog
                );
            } else {
                float t = clampF(rd.y * 0.5f + 0.5f, 0.0f, 1.0f);
                col = Vec3(0.32f + 0.22f * t, 0.52f + 0.24f * t, 0.80f + 0.15f * t);
            }

            uint r8 = cast(uint)(clampF(col.x, 0.0f, 1.0f) * 255.0f + 0.5f);
            uint g8 = cast(uint)(clampF(col.y, 0.0f, 1.0f) * 255.0f + 0.5f);
            uint b8 = cast(uint)(clampF(col.z, 0.0f, 1.0f) * 255.0f + 0.5f);
            uint rgba = (r8 << 24) | (g8 << 16) | (b8 << 8) | 0xFFu;
            st.pixelDigest = (st.pixelDigest ^ rgba) * 0x100000001b3UL;
        }
    }

    return st;
}
