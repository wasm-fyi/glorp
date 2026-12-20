module obj_parser;

import core.simd;
import ldc.simd : equalMask, loadUnaligned;

extern(C) @nogc nothrow:

void* glorp_malloc(size_t size);
void* memcpy(void* dst, const(void)* src, size_t n);
int memcmp(const(void)* a, const(void)* b, size_t n);

struct Vec3 {
    float x, y, z, w;
}

struct Vec2 {
    float u, v;
}

struct FaceTri {
    uint v0, v1, v2;
    uint vt0, vt1, vt2;
    uint vn0, vn1, vn2;
    int matIdx;
    uint smoothGroup;
}

struct MtlMaterial {
    char[48] name;
    uint nameLen;
    float[3] ka;
    float[3] kd;
    float[3] ks;
    float ns;
    float d;
    int illum;
    uint mapHash;
}

struct MeshScene {
    Vec3* verts;
    uint vertCap;
    uint vertCount;

    Vec2* uvs;
    uint uvCap;
    uint uvCount;

    Vec3* norms;
    uint normCap;
    uint normCount;

    FaceTri* tris;
    uint triCap;
    uint triCount;

    MtlMaterial* mtls;
    uint mtlCap;
    uint mtlCount;

    uint objectCount;
    uint groupCount;
    uint simdChunks;
    uint negRelCount;
    uint errors;
}

void initMeshScene(MeshScene* s, uint maxV, uint maxT, uint maxM) {
    s.verts = cast(Vec3*)glorp_malloc(maxV * Vec3.sizeof);
    s.vertCap = maxV;
    s.vertCount = 0;

    s.uvs = cast(Vec2*)glorp_malloc(maxV * Vec2.sizeof);
    s.uvCap = maxV;
    s.uvCount = 0;

    s.norms = cast(Vec3*)glorp_malloc(maxV * Vec3.sizeof);
    s.normCap = maxV;
    s.normCount = 0;

    s.tris = cast(FaceTri*)glorp_malloc(maxT * FaceTri.sizeof);
    s.triCap = maxT;
    s.triCount = 0;

    s.mtls = cast(MtlMaterial*)glorp_malloc(maxM * MtlMaterial.sizeof);
    s.mtlCap = maxM;
    s.mtlCount = 0;

    s.objectCount = 0;
    s.groupCount = 0;
    s.simdChunks = 0;
    s.negRelCount = 0;
    s.errors = 0;
}

// SIMD128 16-byte chunk newline scanner
uint simdFindNewline(const(ubyte)* p, uint i, uint len, ref uint simdChunks) {
    ubyte16 v_nl = '\n';
    while (i + 16 <= len) {
        ubyte16 chunk = loadUnaligned(cast(const(ubyte16)*)(p + i));
        byte16 eq = equalMask!ubyte16(chunk, v_nl);
        ulong2* u = cast(ulong2*)&eq;
        if (((*u)[0] | (*u)[1]) != 0) {
            for (uint k = 0; k < 16; k++) {
                if (p[i + k] == '\n') return i + k;
            }
        }
        i += 16;
        simdChunks++;
    }
    while (i < len && p[i] != '\n') i++;
    return i;
}

private uint skipWs(const(ubyte)* p, uint i, uint end) {
    while (i < end && (p[i] == ' ' || p[i] == '\t' || p[i] == '\r')) i++;
    return i;
}

private float parseFloatTok(const(ubyte)* p, ref uint i, uint end) {
    i = skipWs(p, i, end);
    if (i >= end) return 0.0f;

    bool neg = false;
    if (p[i] == '-') { neg = true; i++; }
    else if (p[i] == '+') { i++; }

    double val = 0.0;
    while (i < end && p[i] >= '0' && p[i] <= '9') {
        val = val * 10.0 + cast(double)(p[i] - '0');
        i++;
    }
    if (i < end && p[i] == '.') {
        i++;
        double frac = 0.1;
        while (i < end && p[i] >= '0' && p[i] <= '9') {
            val += cast(double)(p[i] - '0') * frac;
            frac *= 0.1;
            i++;
        }
    }
    if (i < end && (p[i] == 'e' || p[i] == 'E')) {
        i++;
        bool eneg = false;
        if (i < end && p[i] == '-') { eneg = true; i++; }
        else if (i < end && p[i] == '+') { i++; }
        int exp = 0;
        while (i < end && p[i] >= '0' && p[i] <= '9') {
            exp = exp * 10 + cast(int)(p[i] - '0');
            i++;
        }
        double pow10 = 1.0;
        for (int e = 0; e < exp && e < 20; e++) pow10 *= 10.0;
        if (eneg) val /= pow10;
        else val *= pow10;
    }
    return cast(float)(neg ? -val : val);
}

private int parseIntTok(const(ubyte)* p, ref uint i, uint end, ref bool ok) {
    ok = false;
    if (i >= end) return 0;
    bool neg = false;
    if (p[i] == '-') { neg = true; i++; }
    else if (p[i] == '+') { i++; }
    if (i >= end || p[i] < '0' || p[i] > '9') return 0;
    ok = true;
    int v = 0;
    while (i < end && p[i] >= '0' && p[i] <= '9') {
        v = v * 10 + cast(int)(p[i] - '0');
        i++;
    }
    return neg ? -v : v;
}

private bool tokEq(const(ubyte)* p, uint s, uint e, const(char)* lit) {
    uint len = e - s;
    uint k = 0;
    while (lit[k] != 0) k++;
    if (len != k) return false;
    for (uint j = 0; j < len; j++) {
        if (p[s + j] != cast(ubyte)lit[j]) return false;
    }
    return true;
}

private uint fnvStr(const(ubyte)* p, uint s, uint e) {
    uint h = 2166136261u;
    for (uint i = s; i < e; i++) {
        h ^= p[i];
        h *= 16777619u;
    }
    return h;
}

void parseMtl(MeshScene* sc, const(ubyte)* buf, uint len) {
    uint i = 0;
    int cur = -1;
    while (i < len) {
        uint le = simdFindNewline(buf, i, len, sc.simdChunks);
        uint p = skipWs(buf, i, le);
        if (p < le && buf[p] != '#') {
            uint ks = p;
            while (p < le && buf[p] != ' ' && buf[p] != '\t' && buf[p] != '\r') p++;
            if (tokEq(buf, ks, p, "newmtl")) {
                p = skipWs(buf, p, le);
                uint ns = p;
                while (p < le && buf[p] != ' ' && buf[p] != '\t' && buf[p] != '\r') p++;
                if (sc.mtlCount < sc.mtlCap) {
                    cur = cast(int)sc.mtlCount++;
                    MtlMaterial* m = &sc.mtls[cur];
                    uint nl = p - ns;
                    if (nl > 47) nl = 47;
                    for (uint k = 0; k < nl; k++) m.name[k] = cast(char)buf[ns + k];
                    m.name[nl] = 0;
                    m.nameLen = nl;
                    m.ka = [0.1f, 0.1f, 0.1f];
                    m.kd = [0.8f, 0.8f, 0.8f];
                    m.ks = [0.2f, 0.2f, 0.2f];
                    m.ns = 32.0f;
                    m.d = 1.0f;
                    m.illum = 2;
                    m.mapHash = 0;
                }
            } else if (cur >= 0) {
                MtlMaterial* m = &sc.mtls[cur];
                if (tokEq(buf, ks, p, "Ka")) {
                    m.ka[0] = parseFloatTok(buf, p, le);
                    m.ka[1] = parseFloatTok(buf, p, le);
                    m.ka[2] = parseFloatTok(buf, p, le);
                } else if (tokEq(buf, ks, p, "Kd")) {
                    m.kd[0] = parseFloatTok(buf, p, le);
                    m.kd[1] = parseFloatTok(buf, p, le);
                    m.kd[2] = parseFloatTok(buf, p, le);
                } else if (tokEq(buf, ks, p, "Ks")) {
                    m.ks[0] = parseFloatTok(buf, p, le);
                    m.ks[1] = parseFloatTok(buf, p, le);
                    m.ks[2] = parseFloatTok(buf, p, le);
                } else if (tokEq(buf, ks, p, "Ns")) {
                    m.ns = parseFloatTok(buf, p, le);
                } else if (tokEq(buf, ks, p, "d")) {
                    m.d = parseFloatTok(buf, p, le);
                } else if (tokEq(buf, ks, p, "illum")) {
                    p = skipWs(buf, p, le);
                    bool ok;
                    m.illum = parseIntTok(buf, p, le, ok);
                } else if (tokEq(buf, ks, p, "map_Kd") || tokEq(buf, ks, p, "map_Bump")) {
                    p = skipWs(buf, p, le);
                    m.mapHash ^= fnvStr(buf, p, le);
                }
            }
        }
        i = (le < len) ? le + 1 : len;
    }
}

private int findMaterial(const(MeshScene)* sc, const(ubyte)* name, uint len) {
    for (uint i = 0; i < sc.mtlCount; i++) {
        if (sc.mtls[i].nameLen == len && memcmp(sc.mtls[i].name.ptr, name, len) == 0) {
            return cast(int)i;
        }
    }
    return -1;
}

private uint resolveObjIdx(int rawIdx, uint totalCount, ref uint negRelCount, ref uint errors) {
    if (rawIdx > 0) {
        uint idx = cast(uint)(rawIdx - 1);
        if (idx >= totalCount) { errors++; return 0; }
        return idx;
    } else if (rawIdx < 0) {
        negRelCount++;
        int resolved = cast(int)totalCount + rawIdx;
        if (resolved < 0 || cast(uint)resolved >= totalCount) { errors++; return 0; }
        return cast(uint)resolved;
    }
    return 0;
}

struct FaceVtx {
    uint v, vt, vn;
}

void parseObj(MeshScene* sc, const(ubyte)* buf, uint len) {
    uint i = 0;
    int curMat = -1;
    uint curSmooth = 0;

    while (i < len) {
        uint le = simdFindNewline(buf, i, len, sc.simdChunks);
        uint p = skipWs(buf, i, le);
        if (p < le && buf[p] != '#') {
            uint ks = p;
            while (p < le && buf[p] != ' ' && buf[p] != '\t' && buf[p] != '\r') p++;

            if (tokEq(buf, ks, p, "v")) {
                float x = parseFloatTok(buf, p, le);
                float y = parseFloatTok(buf, p, le);
                float z = parseFloatTok(buf, p, le);
                p = skipWs(buf, p, le);
                float w = (p < le) ? parseFloatTok(buf, p, le) : 1.0f;
                if (sc.vertCount < sc.vertCap) {
                    sc.verts[sc.vertCount++] = Vec3(x, y, z, w);
                }
            } else if (tokEq(buf, ks, p, "vt")) {
                float u = parseFloatTok(buf, p, le);
                p = skipWs(buf, p, le);
                float v = (p < le) ? parseFloatTok(buf, p, le) : 0.0f;
                if (sc.uvCount < sc.uvCap) {
                    sc.uvs[sc.uvCount++] = Vec2(u, v);
                }
            } else if (tokEq(buf, ks, p, "vn")) {
                float nx = parseFloatTok(buf, p, le);
                float ny = parseFloatTok(buf, p, le);
                float nz = parseFloatTok(buf, p, le);
                if (sc.normCount < sc.normCap) {
                    sc.norms[sc.normCount++] = Vec3(nx, ny, nz, 0.0f);
                }
            } else if (tokEq(buf, ks, p, "f")) {
                FaceVtx[16] poly;
                uint pc = 0;
                while (pc < 16) {
                    p = skipWs(buf, p, le);
                    if (p >= le) break;
                    bool ok;
                    int iv = parseIntTok(buf, p, le, ok);
                    if (!ok) {
                        while (p < le && buf[p] != ' ' && buf[p] != '\t') p++;
                        continue;
                    }
                    FaceVtx fv;
                    fv.v = resolveObjIdx(iv, sc.vertCount, sc.negRelCount, sc.errors);
                    fv.vt = 0;
                    fv.vn = 0;
                    if (p < le && buf[p] == '/') {
                        p++;
                        if (p < le && buf[p] != '/') {
                            int ivt = parseIntTok(buf, p, le, ok);
                            if (ok) fv.vt = resolveObjIdx(ivt, sc.uvCount, sc.negRelCount, sc.errors);
                        }
                        if (p < le && buf[p] == '/') {
                            p++;
                            int ivn = parseIntTok(buf, p, le, ok);
                            if (ok) fv.vn = resolveObjIdx(ivn, sc.normCount, sc.negRelCount, sc.errors);
                        }
                    }
                    poly[pc++] = fv;
                }
                // Fan-triangulate N-gons (triangles, quads, pentagons, ...)
                for (uint k = 1; k + 1 < pc; k++) {
                    if (sc.triCount < sc.triCap) {
                        sc.tris[sc.triCount++] = FaceTri(
                            poly[0].v, poly[k].v, poly[k + 1].v,
                            poly[0].vt, poly[k].vt, poly[k + 1].vt,
                            poly[0].vn, poly[k].vn, poly[k + 1].vn,
                            curMat, curSmooth
                        );
                    }
                }
            } else if (tokEq(buf, ks, p, "usemtl")) {
                p = skipWs(buf, p, le);
                uint ns = p;
                while (p < le && buf[p] != ' ' && buf[p] != '\t' && buf[p] != '\r') p++;
                curMat = findMaterial(sc, buf + ns, p - ns);
            } else if (tokEq(buf, ks, p, "o")) {
                sc.objectCount++;
            } else if (tokEq(buf, ks, p, "g")) {
                sc.groupCount++;
            } else if (tokEq(buf, ks, p, "s")) {
                p = skipWs(buf, p, le);
                if (tokEq(buf, p, le, "off")) curSmooth = 0;
                else {
                    bool ok;
                    int sg = parseIntTok(buf, p, le, ok);
                    curSmooth = ok ? cast(uint)sg : 1;
                }
            }
        }
        i = (le < len) ? le + 1 : len;
    }
}

struct AabbResult {
    float4 minV;
    float4 maxV;
    float4 sumV;
}

AabbResult computeBoundsSimd(const(MeshScene)* sc) {
    float4 mn = [1e9f, 1e9f, 1e9f, 1e9f];
    float4 mx = [-1e9f, -1e9f, -1e9f, -1e9f];
    float4 sm = [0.0f, 0.0f, 0.0f, 0.0f];

    for (uint i = 0; i < sc.vertCount; i++) {
        float4 v = loadUnaligned(cast(const(float4)*)&sc.verts[i]);
        sm = sm + v;
        for (uint k = 0; k < 4; k++) {
            if (v[k] < mn[k]) mn[k] = v[k];
            if (v[k] > mx[k]) mx[k] = v[k];
        }
    }
    return AabbResult(mn, mx, sm);
}
