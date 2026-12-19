module main;

import obj_parser;

extern(C) @nogc nothrow:

void glorp_heap_reset();
void* glorp_malloc(size_t size);
void* memcpy(void* dst, const(void)* src, size_t n);
ulong XXH64(const(void)* input, size_t length, ulong seed);
double sin(double x);
double cos(double x);

private void appendStr(ubyte* buf, ref uint pos, uint cap, const(char)* s) {
    uint k = 0;
    while (s[k] != 0 && pos < cap) {
        buf[pos++] = cast(ubyte)s[k++];
    }
}

private void appendInt(ubyte* buf, ref uint pos, uint cap, int v) {
    if (v < 0 && pos < cap) {
        buf[pos++] = '-';
        v = -v;
    }
    char[16] tmp;
    int n = 0;
    if (v == 0) tmp[n++] = '0';
    else {
        while (v > 0) {
            tmp[n++] = cast(char)('0' + (v % 10));
            v /= 10;
        }
    }
    for (int i = n - 1; i >= 0 && pos < cap; i--) {
        buf[pos++] = cast(ubyte)tmp[i];
    }
}

private void appendFixed3(ubyte* buf, ref uint pos, uint cap, double d) {
    if (d < 0.0) {
        if (pos < cap) buf[pos++] = '-';
        d = -d;
    }
    int scaled = cast(int)(d * 1000.0 + 0.5);
    int ip = scaled / 1000;
    int fp = scaled % 1000;
    appendInt(buf, pos, cap, ip);
    if (pos < cap) buf[pos++] = '.';
    if (pos + 2 < cap) {
        buf[pos++] = cast(ubyte)('0' + (fp / 100));
        buf[pos++] = cast(ubyte)('0' + ((fp / 10) % 10));
        buf[pos++] = cast(ubyte)('0' + (fp % 10));
    }
}

private uint buildMtlDoc(ubyte* buf, uint cap) {
    uint pos = 0;
    appendStr(buf, pos, cap,
        `# Glorp PBR Material Library
newmtl brushed_steel
Ka 0.150 0.150 0.160
Kd 0.620 0.640 0.670
Ks 0.850 0.850 0.900
Ns 128.000
d 1.000
illum 2
map_Kd textures/steel_albedo.png

newmtl anodized_amber
Ka 0.200 0.120 0.040
Kd 0.910 0.520 0.110
Ks 0.700 0.550 0.300
Ns 64.500
d 0.950
illum 2
map_Kd textures/amber_diffuse.png
map_Bump textures/amber_nrm.png

newmtl matte_slate
Ka 0.050 0.060 0.070
Kd 0.240 0.270 0.310
Ks 0.100 0.100 0.100
Ns 12.000
d 1.000
illum 1
`
    );
    return pos;
}

private uint buildObjMesh(ubyte* buf, uint cap, uint rings, uint segs) {
    uint pos = 0;
    appendStr(buf, pos, cap, "mtllib scene.mtl\no torus_grid_assembly\ng torus_body\ns 1\nusemtl brushed_steel\n");

    // Generate torus vertices, UVs, normals
    double R = 2.4;
    double r = 0.75;
    for (uint i = 0; i < rings; i++) {
        double u = (cast(double)i / cast(double)rings) * 6.28318530718;
        double cu = cos(u), su = sin(u);
        for (uint j = 0; j < segs; j++) {
            double v = (cast(double)j / cast(double)segs) * 6.28318530718;
            double cv = cos(v), sv = sin(v);
            double px = (R + r * cv) * cu;
            double py = (R + r * cv) * su;
            double pz = r * sv;

            appendStr(buf, pos, cap, "v ");
            appendFixed3(buf, pos, cap, px); appendStr(buf, pos, cap, " ");
            appendFixed3(buf, pos, cap, py); appendStr(buf, pos, cap, " ");
            appendFixed3(buf, pos, cap, pz); appendStr(buf, pos, cap, "\n");

            appendStr(buf, pos, cap, "vt ");
            appendFixed3(buf, pos, cap, cast(double)i / cast(double)rings); appendStr(buf, pos, cap, " ");
            appendFixed3(buf, pos, cap, cast(double)j / cast(double)segs); appendStr(buf, pos, cap, "\n");

            appendStr(buf, pos, cap, "vn ");
            appendFixed3(buf, pos, cap, cv * cu); appendStr(buf, pos, cap, " ");
            appendFixed3(buf, pos, cap, cv * su); appendStr(buf, pos, cap, " ");
            appendFixed3(buf, pos, cap, sv); appendStr(buf, pos, cap, "\n");
        }
    }

    // Quad faces (fan-triangulated into 2 triangles each)
    for (uint i = 0; i < rings; i++) {
        uint ni = (i + 1) % rings;
        if (i == rings / 2) appendStr(buf, pos, cap, "usemtl anodized_amber\ns 2\n");
        for (uint j = 0; j < segs; j++) {
            uint nj = (j + 1) % segs;
            int a = cast(int)(i * segs + j + 1);
            int b = cast(int)(ni * segs + j + 1);
            int c = cast(int)(ni * segs + nj + 1);
            int d = cast(int)(i * segs + nj + 1);
            appendStr(buf, pos, cap, "f ");
            appendInt(buf, pos, cap, a); appendStr(buf, pos, cap, "/"); appendInt(buf, pos, cap, a); appendStr(buf, pos, cap, "/"); appendInt(buf, pos, cap, a); appendStr(buf, pos, cap, " ");
            appendInt(buf, pos, cap, b); appendStr(buf, pos, cap, "/"); appendInt(buf, pos, cap, b); appendStr(buf, pos, cap, "/"); appendInt(buf, pos, cap, b); appendStr(buf, pos, cap, " ");
            appendInt(buf, pos, cap, c); appendStr(buf, pos, cap, "/"); appendInt(buf, pos, cap, c); appendStr(buf, pos, cap, "/"); appendInt(buf, pos, cap, c); appendStr(buf, pos, cap, " ");
            appendInt(buf, pos, cap, d); appendStr(buf, pos, cap, "/"); appendInt(buf, pos, cap, d); appendStr(buf, pos, cap, "/"); appendInt(buf, pos, cap, d); appendStr(buf, pos, cap, "\n");
        }
    }

    // Append negative-indexed pentagon cap and pedestals
    appendStr(buf, pos, cap,
        `o cap_pedestal
g pentagon_top
usemtl matte_slate
s off
v 0.000 0.000 -1.500
v 1.200 0.000 -1.500
v 1.500 1.100 -1.500
v 0.600 1.800 -1.500
v -0.300 1.100 -1.500
vn 0.000 0.000 -1.000
f -5//-1 -4//-1 -3//-1 -2//-1 -1//-1
f -5 -4 -3 -2 -1
`
    );
    return pos;
}

ulong benchmark() {
    glorp_heap_reset();

    const uint MTL_CAP = 8192;
    const uint OBJ_CAP = 262144;
    ubyte* mtlBuf = cast(ubyte*)glorp_malloc(MTL_CAP);
    ubyte* objBuf = cast(ubyte*)glorp_malloc(OBJ_CAP);

    uint mtlLen = buildMtlDoc(mtlBuf, MTL_CAP);
    uint objLen = buildObjMesh(objBuf, OBJ_CAP, 24, 16);

    ulong h = 0x9E3779B97F4A7C15UL;
    for (uint pass = 0; pass < 4; pass++) {
        MeshScene sc;
        initMeshScene(&sc, 2048, 4096, 16);
        parseMtl(&sc, mtlBuf, mtlLen);
        parseObj(&sc, objBuf, objLen);

        AabbResult bounds = computeBoundsSimd(&sc);
        h = XXH64(&sc.vertCount, sc.vertCount.sizeof, h);
        h = XXH64(&sc.triCount, sc.triCount.sizeof, h);
        h = XXH64(&sc.negRelCount, sc.negRelCount.sizeof, h);
        h = XXH64(&sc.errors, sc.errors.sizeof, h);
        h = XXH64(sc.tris, sc.triCount * FaceTri.sizeof, h);

        int[12] qbounds;
        for (uint k = 0; k < 4; k++) {
            qbounds[k]     = cast(int)(bounds.minV[k] * 1000.0f);
            qbounds[k + 4] = cast(int)(bounds.maxV[k] * 1000.0f);
            qbounds[k + 8] = cast(int)(bounds.sumV[k] * 100.0f);
        }
        h = XXH64(qbounds.ptr, qbounds.sizeof, h);
    }
    return h;
}
