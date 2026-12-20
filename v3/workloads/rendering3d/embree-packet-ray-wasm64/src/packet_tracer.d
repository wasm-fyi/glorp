module packet_tracer;

import core.simd;
import ldc.simd;
import math3d;
import scene;
import bvh;

@nogc nothrow:

struct RayPacket4 {
    float4 ox, oy, oz;
    float4 dx, dy, dz;
    float4 ix, iy, iz;
    float4 tnear, tfar;
    float4 u, v;
    int4 primId;
    int4 activeMask; // -1 for active lane, 0 for inactive
}

struct RenderOutput {
    ubyte* rgb;
    uint width;
    uint height;
    uint primaryHits;
    uint shadowHits;
    ulong packetBoxTests;
    ulong packetTriTests;
}

private float safeInv(float d) {
    if (d >= 0.0f) return d < 1e-8f ? 1e8f : 1.0f / d;
    return d > -1e-8f ? -1e8f : 1.0f / d;
}

private uint packetIntersectsBox(const ref RayPacket4 pkt, const ref AABB box) {
    float4 bminx = splat4(box.bmin.x);
    float4 bmaxx = splat4(box.bmax.x);
    float4 t0x = (bminx - pkt.ox) * pkt.ix;
    float4 t1x = (bmaxx - pkt.ox) * pkt.ix;
    float4 tmin = maxF4(pkt.tnear, minF4(t0x, t1x));
    float4 tmax = minF4(pkt.tfar, maxF4(t0x, t1x));

    float4 bminy = splat4(box.bmin.y);
    float4 bmaxy = splat4(box.bmax.y);
    float4 t0y = (bminy - pkt.oy) * pkt.iy;
    float4 t1y = (bmaxy - pkt.oy) * pkt.iy;
    tmin = maxF4(tmin, minF4(t0y, t1y));
    tmax = minF4(tmax, maxF4(t0y, t1y));

    float4 bminz = splat4(box.bmin.z);
    float4 bmaxz = splat4(box.bmax.z);
    float4 t0z = (bminz - pkt.oz) * pkt.iz;
    float4 t1z = (bmaxz - pkt.oz) * pkt.iz;
    tmin = maxF4(tmin, minF4(t0z, t1z));
    tmax = minF4(tmax, maxF4(t0z, t1z));

    int4 hit = greaterOrEqualMask!float4(tmax, tmin) & pkt.activeMask;
    return llvmWasmBitmask4(hit) & 0xFu;
}

// Embree-style 4-ray coherent SIMD128 Möller-Trumbore triangle intersection
private void intersectPacketTri4(ref RayPacket4 pkt, const ref Triangle tri, uint tid) {
    float4 v0x = splat4(tri.v0.x);
    float4 v0y = splat4(tri.v0.y);
    float4 v0z = splat4(tri.v0.z);
    float4 e1x = splat4(tri.e1.x);
    float4 e1y = splat4(tri.e1.y);
    float4 e1z = splat4(tri.e1.z);
    float4 e2x = splat4(tri.e2.x);
    float4 e2y = splat4(tri.e2.y);
    float4 e2z = splat4(tri.e2.z);

    float4 px, py, pz;
    cross4(pkt.dx, pkt.dy, pkt.dz, e2x, e2y, e2z, px, py, pz);

    float4 det = dot4(e1x, e1y, e1z, px, py, pz);
    int4 detValid = greaterMask!float4(absF4(det), splat4(1e-8f)) & pkt.activeMask;
    if (llvmWasmBitmask4(detValid) == 0) return;

    float4 detSafe = selectF4(detValid, det, splat4(1.0f));
    float4 invDet = splat4(1.0f) / detSafe;

    float4 tx = pkt.ox - v0x;
    float4 ty = pkt.oy - v0y;
    float4 tz = pkt.oz - v0z;

    float4 u = dot4(tx, ty, tz, px, py, pz) * invDet;
    float4 zero = splat4(0.0f);
    float4 one = splat4(1.0f);
    int4 valid = detValid & greaterOrEqualMask!float4(u, zero) & greaterOrEqualMask!float4(one, u);
    if (llvmWasmBitmask4(valid) == 0) return;

    float4 qx, qy, qz;
    cross4(tx, ty, tz, e1x, e1y, e1z, qx, qy, qz);

    float4 v = dot4(pkt.dx, pkt.dy, pkt.dz, qx, qy, qz) * invDet;
    valid &= greaterOrEqualMask!float4(v, zero) & greaterOrEqualMask!float4(one, u + v);
    if (llvmWasmBitmask4(valid) == 0) return;

    float4 t = dot4(e2x, e2y, e2z, qx, qy, qz) * invDet;
    valid &= greaterOrEqualMask!float4(t, pkt.tnear) & greaterMask!float4(pkt.tfar, t);
    if (llvmWasmBitmask4(valid) == 0) return;

    pkt.tfar = selectF4(valid, t, pkt.tfar);
    pkt.u = selectF4(valid, u, pkt.u);
    pkt.v = selectF4(valid, v, pkt.v);
    pkt.primId = selectI4(valid, splatI4(cast(int)tid), pkt.primId);
}

void tracePacketClosest4(
    const ref Scene sc,
    const ref BVH bvh,
    ref RayPacket4 pkt,
    ref ulong boxTests,
    ref ulong triTests
) {
    uint[96] stack;
    int sp = 0;
    stack[sp++] = 0;

    while (sp > 0) {
        uint idx = stack[--sp];
        const BVHNode* n = &bvh.nodes[idx];
        boxTests++;
        if (packetIntersectsBox(pkt, n.bounds) == 0) continue;

        if (n.count > 0) {
            for (uint i = 0; i < n.count; i++) {
                uint tid = bvh.triIndices[n.first + i];
                triTests++;
                intersectPacketTri4(pkt, sc.tris[tid], tid);
            }
        } else {
            if (sp + 2 <= 96) {
                stack[sp++] = n.right;
                stack[sp++] = n.left;
            }
        }
    }
}

int4 tracePacketOccluded4(
    const ref Scene sc,
    const ref BVH bvh,
    ref RayPacket4 pkt,
    ref ulong boxTests,
    ref ulong triTests
) {
    uint[96] stack;
    int sp = 0;
    stack[sp++] = 0;
    int4 occluded = splatI4(0);

    while (sp > 0) {
        uint idx = stack[--sp];
        const BVHNode* n = &bvh.nodes[idx];
        boxTests++;
        if (packetIntersectsBox(pkt, n.bounds) == 0) continue;

        if (n.count > 0) {
            for (uint i = 0; i < n.count; i++) {
                uint tid = bvh.triIndices[n.first + i];
                triTests++;
                intersectPacketTri4(pkt, sc.tris[tid], tid);
                int4 hitNow = greaterOrEqualMask!int4(pkt.primId, splatI4(0));
                occluded |= hitNow;
                pkt.activeMask &= ~hitNow;
                if ((llvmWasmBitmask4(pkt.activeMask) & 0xFu) == 0) {
                    return occluded;
                }
            }
        } else {
            if (sp + 2 <= 96) {
                stack[sp++] = n.right;
                stack[sp++] = n.left;
            }
        }
    }
    return occluded;
}

private ubyte tonemap(float v) {
    float x = v / (1.0f + v);
    float g = powf(clampf(x, 0.0f, 1.0f), 1.0f / 2.2f);
    int q = cast(int)(g * 255.0f + 0.5f);
    return cast(ubyte)(q < 0 ? 0 : (q > 255 ? 255 : q));
}

RenderOutput renderPacketScene(const ref Scene sc, const ref BVH bvh, uint width, uint height) {
    ubyte* rgb = cast(ubyte*)glorp_malloc(width * height * 3);

    Vec3 camPos = Vec3(0.0f, 1.35f, 4.3f);
    Vec3 camTarget = Vec3(0.0f, 0.05f, -0.8f);
    Vec3 fwd = norm3(camTarget - camPos);
    Vec3 right = norm3(cross3(fwd, Vec3(0.0f, 1.0f, 0.0f)));
    Vec3 up = cross3(right, fwd);
    float halfH = cast(float)tan(0.5 * 50.0 * 3.14159265358979323846 / 180.0);
    float halfW = halfH * (cast(float)width / cast(float)height);

    Vec3 lightPos = Vec3(2.6f, 4.2f, 2.8f);
    Vec3 lightCol = Vec3(14.0f, 13.0f, 11.5f);

    uint primaryHits = 0;
    uint shadowHits = 0;
    ulong boxTests = 0;
    ulong triTests = 0;

    // Trace coherent 2x2 ray packets across the framebuffer
    for (uint py = 0; py < height; py += 2) {
        for (uint px = 0; px < width; px += 2) {
            RayPacket4 pkt;
            pkt.ox = splat4(camPos.x);
            pkt.oy = splat4(camPos.y);
            pkt.oz = splat4(camPos.z);

            float4 dx, dy, dz, ix, iy, iz;
            for (int lane = 0; lane < 4; lane++) {
                uint lx = px + (lane & 1);
                uint ly = py + (lane >> 1);
                float ndcX = 2.0f * (cast(float)lx + 0.5f) / cast(float)width - 1.0f;
                float ndcY = 1.0f - 2.0f * (cast(float)ly + 0.5f) / cast(float)height;
                Vec3 d = norm3(fwd + right * (ndcX * halfW) + up * (ndcY * halfH));
                dx[lane] = d.x;
                dy[lane] = d.y;
                dz[lane] = d.z;
                ix[lane] = safeInv(d.x);
                iy[lane] = safeInv(d.y);
                iz[lane] = safeInv(d.z);
            }
            pkt.dx = dx; pkt.dy = dy; pkt.dz = dz;
            pkt.ix = ix; pkt.iy = iy; pkt.iz = iz;
            pkt.tnear = splat4(1e-4f);
            pkt.tfar = splat4(100.0f);
            pkt.u = splat4(0.0f);
            pkt.v = splat4(0.0f);
            pkt.primId = splatI4(-1);
            pkt.activeMask = splatI4(-1);

            tracePacketClosest4(sc, bvh, pkt, boxTests, triTests);

            // Prepare coherent 4-ray shadow packet for lanes that hit geometry
            RayPacket4 spkt;
            spkt.activeMask = splatI4(0);
            Vec3[4] hitPos;
            Vec3[4] hitNorm;
            uint[4] hitTri;

            for (int lane = 0; lane < 4; lane++) {
                int pid = pkt.primId[lane];
                if (pid >= 0) {
                    primaryHits++;
                    hitTri[lane] = cast(uint)pid;
                    const Triangle* tri = &sc.tris[pid];
                    Vec3 rdir = Vec3(pkt.dx[lane], pkt.dy[lane], pkt.dz[lane]);
                    Vec3 n = dot3(tri.normal, rdir) < 0.0f ? tri.normal : tri.normal * -1.0f;
                    Vec3 hp = camPos + rdir * pkt.tfar[lane];
                    hitPos[lane] = hp;
                    hitNorm[lane] = n;

                    Vec3 toL = lightPos - hp;
                    float dist2 = dot3(toL, toL);
                    float dist = sqrtf_s(fmaxf_s(1e-6f, dist2));
                    Vec3 ldir = toL * (1.0f / dist);

                    if (dot3(n, ldir) > 0.0f) {
                        Vec3 so = hp + n * 1e-3f;
                        spkt.ox[lane] = so.x; spkt.oy[lane] = so.y; spkt.oz[lane] = so.z;
                        spkt.dx[lane] = ldir.x; spkt.dy[lane] = ldir.y; spkt.dz[lane] = ldir.z;
                        spkt.ix[lane] = safeInv(ldir.x);
                        spkt.iy[lane] = safeInv(ldir.y);
                        spkt.iz[lane] = safeInv(ldir.z);
                        spkt.tnear[lane] = 1e-3f;
                        spkt.tfar[lane] = dist - 2e-3f;
                        spkt.activeMask[lane] = -1;
                    } else {
                        spkt.ox[lane] = 0.0f; spkt.oy[lane] = 0.0f; spkt.oz[lane] = 0.0f;
                        spkt.dx[lane] = 0.0f; spkt.dy[lane] = 1.0f; spkt.dz[lane] = 0.0f;
                        spkt.ix[lane] = 1e8f; spkt.iy[lane] = 1.0f; spkt.iz[lane] = 1e8f;
                        spkt.tnear[lane] = 1e-3f;
                        spkt.tfar[lane] = 1.0f;
                    }
                } else {
                    spkt.ox[lane] = 0.0f; spkt.oy[lane] = 0.0f; spkt.oz[lane] = 0.0f;
                    spkt.dx[lane] = 0.0f; spkt.dy[lane] = 1.0f; spkt.dz[lane] = 0.0f;
                    spkt.ix[lane] = 1e8f; spkt.iy[lane] = 1.0f; spkt.iz[lane] = 1e8f;
                    spkt.tnear[lane] = 1e-3f;
                    spkt.tfar[lane] = 1.0f;
                }
            }
            spkt.u = splat4(0.0f);
            spkt.v = splat4(0.0f);
            spkt.primId = splatI4(-1);

            int4 occMask = splatI4(0);
            if ((llvmWasmBitmask4(spkt.activeMask) & 0xFu) != 0) {
                occMask = tracePacketOccluded4(sc, bvh, spkt, boxTests, triTests);
            }

            for (int lane = 0; lane < 4; lane++) {
                uint lx = px + (lane & 1);
                uint ly = py + (lane >> 1);
                Vec3 col;
                if (pkt.primId[lane] < 0) {
                    float tSky = 0.5f * (pkt.dy[lane] + 1.0f);
                    col = Vec3(0.18f, 0.26f, 0.40f) * (1.0f - tSky) + Vec3(0.62f, 0.78f, 0.96f) * tSky;
                } else {
                    const Triangle* tri = &sc.tris[hitTri[lane]];
                    const Material* mat = &sc.mats[tri.matId];
                    Vec3 n = hitNorm[lane];
                    Vec3 hp = hitPos[lane];
                    Vec3 rdir = Vec3(pkt.dx[lane], pkt.dy[lane], pkt.dz[lane]);

                    Vec3 skyAmb = Vec3(0.15f, 0.18f, 0.24f) * (0.5f + 0.5f * n.y);
                    col = mat.albedo * skyAmb;

                    if (occMask[lane] != 0) {
                        shadowHits++;
                    } else {
                        Vec3 toL = lightPos - hp;
                        float dist2 = dot3(toL, toL);
                        float dist = sqrtf_s(fmaxf_s(1e-6f, dist2));
                        Vec3 ldir = toL * (1.0f / dist);
                        float ndotl = fmaxf_s(0.0f, dot3(n, ldir));
                        if (ndotl > 0.0f) {
                            Vec3 hvec = norm3(ldir - rdir);
                            float ndoth = fmaxf_s(0.0f, dot3(n, hvec));
                            float spec = powf(ndoth, mat.shininess) * mat.specular;
                            float atten = 1.0f / fmaxf_s(0.5f, dist2);
                            col = col + (mat.albedo + Vec3(spec, spec, spec)) * lightCol * (ndotl * atten);
                        }
                    }
                }

                uint off = (ly * width + lx) * 3;
                rgb[off + 0] = tonemap(col.x);
                rgb[off + 1] = tonemap(col.y);
                rgb[off + 2] = tonemap(col.z);
            }
        }
    }

    return RenderOutput(rgb, width, height, primaryHits, shadowHits, boxTests, triTests);
}
