#include "tutte.hpp"
#include "glorp_shim.h"
#include <math.h>

static void* alloc_zero(size_t bytes) {
  void* p = glorp_malloc(bytes);
  if (p) {
    uint8_t* b = static_cast<uint8_t*>(p);
    for (size_t i = 0; i < bytes; i++) b[i] = 0;
  }
  return p;
}

Mesh* build_bumped_grid_mesh(int32_t nx, int32_t ny) {
  Mesh* m = static_cast<Mesh*>(alloc_zero(sizeof(Mesh)));
  m->num_verts = nx * ny;
  m->num_tris = 2 * (nx - 1) * (ny - 1);
  m->pos = static_cast<Vec3*>(alloc_zero(sizeof(Vec3) * m->num_verts));
  m->tris = static_cast<Tri*>(alloc_zero(sizeof(Tri) * m->num_tris));

  for (int32_t j = 0; j < ny; j++) {
    double v = static_cast<double>(j) / static_cast<double>(ny - 1);
    for (int32_t i = 0; i < nx; i++) {
      double u = static_cast<double>(i) / static_cast<double>(nx - 1);
      // Anisotropic stretch + radial saddle bump in 3D
      double sx = (u - 0.5) * 2.4 + 0.12 * sin(M_PI * v) * cos(M_PI * u);
      double sy = (v - 0.5) * 1.9 + 0.08 * sin(2.0 * M_PI * u);
      double r2 = sx * sx + sy * sy;
      double sz = 0.75 * exp(-1.6 * r2) + 0.18 * sin(3.0 * u) * cos(2.5 * v);
      m->pos[j * nx + i] = Vec3{sx, sy, sz};
    }
  }

  int32_t t = 0;
  for (int32_t j = 0; j < ny - 1; j++) {
    for (int32_t i = 0; i < nx - 1; i++) {
      int32_t v00 = j * nx + i;
      int32_t v10 = v00 + 1;
      int32_t v01 = (j + 1) * nx + i;
      int32_t v11 = v01 + 1;
      if (((i + j) & 1) == 0) {
        m->tris[t++] = Tri{v00, v10, v11};
        m->tris[t++] = Tri{v00, v11, v01};
      } else {
        m->tris[t++] = Tri{v00, v10, v01};
        m->tris[t++] = Tri{v10, v11, v01};
      }
    }
  }
  return m;
}

Mesh* build_polar_disk_mesh(int32_t rings, int32_t sectors) {
  Mesh* m = static_cast<Mesh*>(alloc_zero(sizeof(Mesh)));
  m->num_verts = 1 + rings * sectors;
  m->num_tris = sectors + (rings - 1) * sectors * 2;
  m->pos = static_cast<Vec3*>(alloc_zero(sizeof(Vec3) * m->num_verts));
  m->tris = static_cast<Tri*>(alloc_zero(sizeof(Tri) * m->num_tris));

  m->pos[0] = Vec3{0.0, 0.0, 0.85};
  for (int32_t r = 1; r <= rings; r++) {
    double frac = static_cast<double>(r) / static_cast<double>(rings);
    double rad = 0.25 + 1.45 * pow(frac, 1.15);
    double twist = 0.35 * sin(M_PI * frac);
    for (int32_t s = 0; s < sectors; s++) {
      double th = 2.0 * M_PI * static_cast<double>(s) / static_cast<double>(sectors) + twist;
      double x = rad * cos(th) * (1.0 + 0.14 * cos(3.0 * th));
      double y = rad * sin(th) * (1.0 + 0.10 * sin(2.0 * th));
      double z = 0.85 * cos(0.95 * frac * M_PI * 0.5) + 0.12 * sin(4.0 * th) * frac;
      m->pos[1 + (r - 1) * sectors + s] = Vec3{x, y, z};
    }
  }

  int32_t t = 0;
  for (int32_t s = 0; s < sectors; s++) {
    int32_t s1 = (s + 1) % sectors;
    m->tris[t++] = Tri{0, 1 + s, 1 + s1};
  }
  for (int32_t r = 1; r < rings; r++) {
    int32_t base0 = 1 + (r - 1) * sectors;
    int32_t base1 = 1 + r * sectors;
    for (int32_t s = 0; s < sectors; s++) {
      int32_t s1 = (s + 1) % sectors;
      int32_t a = base0 + s;
      int32_t b = base0 + s1;
      int32_t c = base1 + s1;
      int32_t d = base1 + s;
      m->tris[t++] = Tri{a, d, c};
      m->tris[t++] = Tri{a, c, b};
    }
  }
  return m;
}

bool extract_ordered_rings_and_boundary(Mesh* m) {
  const int32_t nv = m->num_verts;
  const int32_t nt = m->num_tris;

  // Build vertex -> incident half-edges list (3*nt half-edges)
  const int32_t nhe = nt * 3;
  int32_t* he_v0 = static_cast<int32_t*>(alloc_zero(sizeof(int32_t) * nhe));
  int32_t* he_v1 = static_cast<int32_t*>(alloc_zero(sizeof(int32_t) * nhe));
  int32_t* he_next = static_cast<int32_t*>(alloc_zero(sizeof(int32_t) * nhe));
  int32_t* he_twin = static_cast<int32_t*>(alloc_zero(sizeof(int32_t) * nhe));
  int32_t* out_head = static_cast<int32_t*>(alloc_zero(sizeof(int32_t) * nv));
  int32_t* out_next = static_cast<int32_t*>(alloc_zero(sizeof(int32_t) * nhe));
  int32_t* deg = static_cast<int32_t*>(alloc_zero(sizeof(int32_t) * nv));

  for (int32_t i = 0; i < nv; i++) out_head[i] = -1;
  for (int32_t i = 0; i < nhe; i++) {
    he_twin[i] = -1;
    out_next[i] = -1;
  }

  for (int32_t t = 0; t < nt; t++) {
    const Tri& tri = m->tris[t];
    int32_t vs[3] = {tri.a, tri.b, tri.c};
    for (int32_t k = 0; k < 3; k++) {
      int32_t h = t * 3 + k;
      int32_t u = vs[k];
      int32_t v = vs[(k + 1) % 3];
      he_v0[h] = u;
      he_v1[h] = v;
      he_next[h] = t * 3 + ((k + 1) % 3);
      out_next[h] = out_head[u];
      out_head[u] = h;
      deg[u]++;
    }
  }

  // Match twins via outgoing adjacency at destination vertex
  for (int32_t h = 0; h < nhe; h++) {
    if (he_twin[h] != -1) continue;
    int32_t u = he_v0[h];
    int32_t v = he_v1[h];
    for (int32_t c = out_head[v]; c != -1; c = out_next[c]) {
      if (he_v1[c] == u) {
        he_twin[h] = c;
        he_twin[c] = h;
        break;
      }
    }
  }

  m->is_boundary = static_cast<uint8_t*>(alloc_zero(sizeof(uint8_t) * nv));
  int32_t* b_next_v = static_cast<int32_t*>(alloc_zero(sizeof(int32_t) * nv));
  for (int32_t i = 0; i < nv; i++) b_next_v[i] = -1;

  int32_t b_start = -1;
  int32_t b_count = 0;
  for (int32_t h = 0; h < nhe; h++) {
    if (he_twin[h] == -1) {
      int32_t u = he_v0[h];
      int32_t v = he_v1[h];
      m->is_boundary[u] = 1;
      m->is_boundary[v] = 1;
      b_next_v[u] = v;
      if (b_start == -1) b_start = u;
      b_count++;
    }
  }
  if (__builtin_expect(b_start == -1 || b_count < 3, 0)) return false;

  m->boundary_loop = static_cast<int32_t*>(alloc_zero(sizeof(int32_t) * b_count));
  int32_t cur = b_start;
  int32_t idx = 0;
  while (idx < b_count) {
    m->boundary_loop[idx++] = cur;
    cur = b_next_v[cur];
    if (cur == -1 || (cur == b_start && idx < b_count)) break;
  }
  m->boundary_len = idx;
  if (__builtin_expect(idx != b_count || cur != b_start, 0)) return false;

  // Build ordered 1-ring CSR for interior vertices (walking twins CCW around vertex)
  m->ring_ptr = static_cast<int32_t*>(alloc_zero(sizeof(int32_t) * (nv + 1)));
  int32_t total_nbrs = 0;
  for (int32_t i = 0; i < nv; i++) {
    m->ring_ptr[i] = total_nbrs;
    if (!m->is_boundary[i]) {
      total_nbrs += deg[i];
    }
  }
  m->ring_ptr[nv] = total_nbrs;
  m->ring_nbr = static_cast<int32_t*>(alloc_zero(sizeof(int32_t) * total_nbrs));

  for (int32_t i = 0; i < nv; i++) {
    if (m->is_boundary[i]) continue;
    int32_t start_h = out_head[i];
    int32_t cur_h = start_h;
    int32_t write_pos = m->ring_ptr[i];
    int32_t cnt = 0;
    do {
      m->ring_nbr[write_pos++] = he_v1[cur_h];
      cnt++;
      int32_t prev_h = he_next[he_next[cur_h]];
      int32_t tw = he_twin[prev_h];
      if (__builtin_expect(tw == -1, 0)) return false;
      cur_h = tw;
    } while (cur_h != start_h && cnt < deg[i] + 2);
    if (__builtin_expect(cnt != deg[i], 0)) return false;
  }

  return true;
}
