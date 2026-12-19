#include "mesh_codec.h"
#include "glorp_shim.h"
#include <math.h>

static int16_t clamp_i16(double x) {
    if (x > 32767.0) return 32767;
    if (x < -32768.0) return -32768;
    return (int16_t)x;
}

static int8_t clamp_i8(double x) {
    if (x > 127.0) return 127;
    if (x < -128.0) return -128;
    return (int8_t)x;
}

void mesh_gen_grid(ProcMesh *out, size_t nx, size_t nz, uint64_t seed) {
    size_t vcount = nx * nz;
    size_t tcount = (nx - 1) * (nz - 1) * 2;
    size_t icount = tcount * 3;
    MeshVertex *v = (MeshVertex *)glorp_malloc(vcount * sizeof(MeshVertex));
    uint32_t *idx = (uint32_t *)glorp_malloc(icount * sizeof(uint32_t));
    uint64_t rng = seed;

    for (size_t z = 0; z < nz; z++) {
        for (size_t x = 0; x < nx; x++) {
            size_t i = z * nx + x;
            double fx = (double)x / (double)(nx - 1);
            double fz = (double)z / (double)(nz - 1);
            double h = sin(fx * 6.2831853 * 2.0) * cos(fz * 6.2831853 * 2.0) * 0.25
                     + 0.05 * ((double)(glorp_splitmix64(&rng) & 255u) / 255.0);
            v[i].px = clamp_i16((fx - 0.5) * 16000.0);
            v[i].py = clamp_i16(h * 12000.0);
            v[i].pz = clamp_i16((fz - 0.5) * 16000.0);
            v[i].pad = 0;
            double gx = cos(fx * 12.56637) * cos(fz * 12.56637);
            double gz = -sin(fx * 12.56637) * sin(fz * 12.56637);
            double inv = 1.0 / sqrt(gx * gx + 1.0 + gz * gz);
            v[i].nx = clamp_i8(-gx * inv * 127.0);
            v[i].ny = clamp_i8(1.0 * inv * 127.0);
            v[i].nz = clamp_i8(-gz * inv * 127.0);
            v[i].nw = 127;
            v[i].u = (uint16_t)(fx * 65535.0);
            v[i].v = (uint16_t)(fz * 65535.0);
            v[i].r = (uint8_t)(40 + (uint32_t)(fx * 180.0));
            v[i].g = (uint8_t)(120 + (uint32_t)(h * 120.0));
            v[i].b = (uint8_t)(200 - (uint32_t)(fz * 140.0));
            v[i].a = 255;
        }
    }

    size_t k = 0;
    for (size_t z = 0; z < nz - 1; z++) {
        for (size_t x = 0; x < nx - 1; x++) {
            uint32_t a = (uint32_t)(z * nx + x);
            uint32_t b = a + 1;
            uint32_t c = a + (uint32_t)nx;
            uint32_t d = c + 1;
            /* Deliberately shuffle quad order slightly so vcache optimizer has real work */
            if ((x ^ z) & 1u) {
                idx[k++] = a; idx[k++] = c; idx[k++] = b;
                idx[k++] = b; idx[k++] = c; idx[k++] = d;
            } else {
                idx[k++] = a; idx[k++] = d; idx[k++] = b;
                idx[k++] = a; idx[k++] = c; idx[k++] = d;
            }
        }
    }

    out->vertices = v;
    out->indices = idx;
    out->vertex_count = vcount;
    out->index_count = icount;
}

void mesh_gen_torus(ProcMesh *out, size_t rings, size_t sides, uint64_t seed) {
    size_t vcount = rings * sides;
    size_t icount = rings * sides * 6;
    MeshVertex *v = (MeshVertex *)glorp_malloc(vcount * sizeof(MeshVertex));
    uint32_t *idx = (uint32_t *)glorp_malloc(icount * sizeof(uint32_t));
    uint64_t rng = seed;

    const double R = 1.0, r = 0.35;
    for (size_t i = 0; i < rings; i++) {
        double theta = 6.283185307179586 * (double)i / (double)rings;
        double ct = cos(theta), st = sin(theta);
        for (size_t j = 0; j < sides; j++) {
            double phi = 6.283185307179586 * (double)j / (double)sides;
            double cp = cos(phi), sp = sin(phi);
            double jitter = ((double)(glorp_splitmix64(&rng) & 63u) - 32.0) * 0.0005;
            double rad = R + (r + jitter) * cp;
            double px = rad * ct;
            double py = (r + jitter) * sp;
            double pz = rad * st;
            size_t idx_v = i * sides + j;
            v[idx_v].px = clamp_i16(px * 18000.0);
            v[idx_v].py = clamp_i16(py * 18000.0);
            v[idx_v].pz = clamp_i16(pz * 18000.0);
            v[idx_v].pad = 0;
            v[idx_v].nx = clamp_i8(cp * ct * 127.0);
            v[idx_v].ny = clamp_i8(sp * 127.0);
            v[idx_v].nz = clamp_i8(cp * st * 127.0);
            v[idx_v].nw = 127;
            v[idx_v].u = (uint16_t)((double)i / (double)rings * 65535.0);
            v[idx_v].v = (uint16_t)((double)j / (double)sides * 65535.0);
            v[idx_v].r = (uint8_t)(128 + v[idx_v].nx / 2);
            v[idx_v].g = (uint8_t)(128 + v[idx_v].ny / 2);
            v[idx_v].b = (uint8_t)(128 + v[idx_v].nz / 2);
            v[idx_v].a = 255;
        }
    }

    size_t k = 0;
    for (size_t i = 0; i < rings; i++) {
        size_t ni = (i + 1) % rings;
        for (size_t j = 0; j < sides; j++) {
            size_t nj = (j + 1) % sides;
            uint32_t a = (uint32_t)(i * sides + j);
            uint32_t b = (uint32_t)(ni * sides + j);
            uint32_t c = (uint32_t)(ni * sides + nj);
            uint32_t d = (uint32_t)(i * sides + nj);
            idx[k++] = a; idx[k++] = b; idx[k++] = c;
            idx[k++] = a; idx[k++] = c; idx[k++] = d;
        }
    }

    out->vertices = v;
    out->indices = idx;
    out->vertex_count = vcount;
    out->index_count = icount;
}

void mesh_gen_sphere(ProcMesh *out, size_t lat, size_t lon, uint64_t seed) {
    size_t vcount = (lat + 1) * lon;
    size_t icount = lat * lon * 6;
    MeshVertex *v = (MeshVertex *)glorp_malloc(vcount * sizeof(MeshVertex));
    uint32_t *idx = (uint32_t *)glorp_malloc(icount * sizeof(uint32_t));
    uint64_t rng = seed;

    for (size_t i = 0; i <= lat; i++) {
        double theta = 3.141592653589793 * (double)i / (double)lat;
        double st = sin(theta), ct = cos(theta);
        for (size_t j = 0; j < lon; j++) {
            double phi = 6.283185307179586 * (double)j / (double)lon;
            double nx = st * cos(phi);
            double ny = ct;
            double nz = st * sin(phi);
            double r = 1.0 + ((double)(glorp_splitmix64(&rng) & 31u)) * 0.002;
            size_t id = i * lon + j;
            v[id].px = clamp_i16(nx * r * 20000.0);
            v[id].py = clamp_i16(ny * r * 20000.0);
            v[id].pz = clamp_i16(nz * r * 20000.0);
            v[id].pad = 0;
            v[id].nx = clamp_i8(nx * 127.0);
            v[id].ny = clamp_i8(ny * 127.0);
            v[id].nz = clamp_i8(nz * 127.0);
            v[id].nw = 127;
            v[id].u = (uint16_t)((double)j / (double)lon * 65535.0);
            v[id].v = (uint16_t)((double)i / (double)lat * 65535.0);
            v[id].r = (uint8_t)(j * 7u);
            v[id].g = (uint8_t)(i * 11u);
            v[id].b = (uint8_t)(255u - i * 9u);
            v[id].a = 255;
        }
    }

    size_t k = 0;
    for (size_t i = 0; i < lat; i++) {
        for (size_t j = 0; j < lon; j++) {
            size_t nj = (j + 1) % lon;
            uint32_t a = (uint32_t)(i * lon + j);
            uint32_t b = (uint32_t)((i + 1) * lon + j);
            uint32_t c = (uint32_t)((i + 1) * lon + nj);
            uint32_t d = (uint32_t)(i * lon + nj);
            idx[k++] = a; idx[k++] = b; idx[k++] = c;
            idx[k++] = a; idx[k++] = c; idx[k++] = d;
        }
    }

    out->vertices = v;
    out->indices = idx;
    out->vertex_count = vcount;
    out->index_count = icount;
}
