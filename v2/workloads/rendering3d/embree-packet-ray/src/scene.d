module scene;

import math3d;

@nogc nothrow:

struct Triangle {
    Vec3 v0;
    Vec3 e1;
    Vec3 e2;
    Vec3 normal;
    uint matId;
}

struct Material {
    Vec3 albedo;
    float specular;
    float shininess;
}

struct Scene {
    Triangle* tris;
    uint triCount;
    Material* mats;
    uint matCount;
}

private void pushTri(Triangle* tris, ref uint cnt, Vec3 v0, Vec3 v1, Vec3 v2, uint matId) {
    Vec3 e1 = v1 - v0;
    Vec3 e2 = v2 - v0;
    Vec3 n = norm3(cross3(e1, e2));
    tris[cnt++] = Triangle(v0, e1, e2, n, matId);
}

private void addBox(Triangle* tris, ref uint cnt, Vec3 c, Vec3 h, float yaw, uint matId) {
    float cs = cosf(yaw);
    float sn = sinf(yaw);
    Vec3[8] v;
    static immutable float[3][8] corners = [
        [-1, -1, -1], [ 1, -1, -1], [ 1,  1, -1], [-1,  1, -1],
        [-1, -1,  1], [ 1, -1,  1], [ 1,  1,  1], [-1,  1,  1],
    ];
    for (int i = 0; i < 8; i++) {
        float lx = corners[i][0] * h.x;
        float ly = corners[i][1] * h.y;
        float lz = corners[i][2] * h.z;
        v[i] = Vec3(c.x + lx * cs - lz * sn, c.y + ly, c.z + lx * sn + lz * cs);
    }
    static immutable ubyte[3][12] faces = [
        [0, 2, 1], [0, 3, 2],
        [4, 5, 6], [4, 6, 7],
        [0, 1, 5], [0, 5, 4],
        [3, 7, 6], [3, 6, 2],
        [0, 4, 7], [0, 7, 3],
        [1, 2, 6], [1, 6, 5],
    ];
    for (int f = 0; f < 12; f++) {
        pushTri(tris, cnt, v[faces[f][0]], v[faces[f][1]], v[faces[f][2]], matId);
    }
}

private Vec3 spherePt(Vec3 c, float r, float phi, float theta) {
    float sp = sinf(phi);
    return Vec3(c.x + r * sp * cosf(theta), c.y + r * cosf(phi), c.z + r * sp * sinf(theta));
}

private void addSphere(Triangle* tris, ref uint cnt, Vec3 c, float r, int stacks, int slices, uint matId) {
    enum float PI = 3.14159265358979323846f;
    for (int i = 0; i < stacks; i++) {
        float p0 = (cast(float)i / cast(float)stacks) * PI;
        float p1 = (cast(float)(i + 1) / cast(float)stacks) * PI;
        for (int j = 0; j < slices; j++) {
            float t0 = (cast(float)j / cast(float)slices) * 2.0f * PI;
            float t1 = (cast(float)(j + 1) / cast(float)slices) * 2.0f * PI;
            Vec3 a = spherePt(c, r, p0, t0);
            Vec3 b = spherePt(c, r, p1, t0);
            Vec3 d = spherePt(c, r, p1, t1);
            Vec3 e = spherePt(c, r, p0, t1);
            if (i != 0) pushTri(tris, cnt, a, b, e, matId);
            if (i != stacks - 1) pushTri(tris, cnt, b, d, e, matId);
        }
    }
}

private void addWavyFloor(Triangle* tris, ref uint cnt, int nx, int nz, float size, uint matId) {
    float half = size * 0.5f;
    for (int iz = 0; iz < nz; iz++) {
        float z0 = -half + (cast(float)iz / cast(float)nz) * size;
        float z1 = -half + (cast(float)(iz + 1) / cast(float)nz) * size;
        for (int ix = 0; ix < nx; ix++) {
            float x0 = -half + (cast(float)ix / cast(float)nx) * size;
            float x1 = -half + (cast(float)(ix + 1) / cast(float)nx) * size;
            auto h = (float x, float z) => -1.1f + 0.12f * sinf(x * 1.2f) * cosf(z * 1.2f);
            Vec3 p00 = Vec3(x0, h(x0, z0), z0);
            Vec3 p10 = Vec3(x1, h(x1, z0), z0);
            Vec3 p01 = Vec3(x0, h(x0, z1), z1);
            Vec3 p11 = Vec3(x1, h(x1, z1), z1);
            pushTri(tris, cnt, p00, p10, p11, matId);
            pushTri(tris, cnt, p00, p11, p01, matId);
        }
    }
}

Scene buildScene() {
    Triangle* tris = cast(Triangle*)glorp_malloc(Triangle.sizeof * 2048);
    uint cnt = 0;

    addWavyFloor(tris, cnt, 14, 14, 10.0f, 0);
    addSphere(tris, cnt, Vec3(-1.15f, -0.05f, -0.3f), 0.92f, 14, 20, 1);
    addSphere(tris, cnt, Vec3( 1.20f, -0.25f,  0.5f), 0.72f, 12, 18, 2);
    addSphere(tris, cnt, Vec3( 0.10f,  0.95f, -1.6f), 0.58f, 10, 16, 3);

    addBox(tris, cnt, Vec3( 0.0f, -0.45f, -1.9f), Vec3(0.75f, 0.65f, 0.65f), 0.45f, 4);
    addBox(tris, cnt, Vec3(-2.6f,  0.20f, -1.2f), Vec3(0.35f, 1.30f, 0.35f), 0.20f, 4);
    addBox(tris, cnt, Vec3( 2.6f,  0.20f, -1.2f), Vec3(0.35f, 1.30f, 0.35f), -0.20f, 5);
    addBox(tris, cnt, Vec3( 0.0f,  1.00f, -3.6f), Vec3(4.20f, 2.20f, 0.20f), 0.0f, 4);

    Material* mats = cast(Material*)glorp_malloc(Material.sizeof * 6);
    mats[0] = Material(Vec3(0.52f, 0.55f, 0.58f), 0.10f, 16.0f);
    mats[1] = Material(Vec3(0.86f, 0.32f, 0.26f), 0.65f, 64.0f);
    mats[2] = Material(Vec3(0.28f, 0.72f, 0.86f), 0.55f, 48.0f);
    mats[3] = Material(Vec3(0.92f, 0.78f, 0.30f), 0.75f, 96.0f);
    mats[4] = Material(Vec3(0.75f, 0.73f, 0.69f), 0.15f, 20.0f);
    mats[5] = Material(Vec3(0.34f, 0.68f, 0.44f), 0.20f, 24.0f);

    return Scene(tris, cnt, mats, 6);
}
