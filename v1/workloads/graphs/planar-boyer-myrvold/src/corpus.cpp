#include "corpus.hpp"

namespace bm {

namespace {

struct EdgeBuilder {
    Edge *buf = nullptr;
    int32_t count = 0;
    int32_t cap = 0;

    void init(int32_t maxEdges) {
        cap = maxEdges;
        count = 0;
        buf = static_cast<Edge *>(glorp_malloc(static_cast<size_t>(cap) * sizeof(Edge)));
    }

    void add(int32_t u, int32_t v) {
        if (u == v || count >= cap) return;
        if (u > v) {
            int32_t t = u; u = v; v = t;
        }
        buf[count++] = Edge{u, v};
    }

    void addUnique(int32_t u, int32_t v) {
        if (u == v || count >= cap) return;
        if (u > v) {
            int32_t t = u; u = v; v = t;
        }
        for (int32_t i = 0; i < count; i++) {
            if (buf[i].u == u && buf[i].v == v) return;
        }
        buf[count++] = Edge{u, v};
    }

    void destroy() {
        glorp_free(buf);
        buf = nullptr;
        count = 0;
    }
};

// Generates a maximal planar Apollonian triangulation of `n` vertices (3n - 6 edges)
// by iteratively splitting random triangular faces into 3 sub-triangles.
void buildApollonianTriangulation(int32_t n, uint64_t seed, EdgeBuilder &eb) {
    struct Tri { int32_t a, b, c; };
    int32_t maxFaces = 2 * n;
    Tri *faces = static_cast<Tri *>(glorp_malloc(static_cast<size_t>(maxFaces) * sizeof(Tri)));
    int32_t nFaces = 0;

    // Initial triangle (0, 1, 2)
    eb.add(0, 1);
    eb.add(1, 2);
    eb.add(2, 0);
    faces[nFaces++] = Tri{0, 1, 2};

    uint64_t rng = seed;
    for (int32_t v = 3; v < n; v++) {
        int32_t fi = static_cast<int32_t>(glorp_splitmix64(&rng) % static_cast<uint64_t>(nFaces));
        Tri f = faces[fi];
        eb.add(v, f.a);
        eb.add(v, f.b);
        eb.add(v, f.c);
        faces[fi] = Tri{f.a, f.b, v};
        faces[nFaces++] = Tri{f.b, f.c, v};
        faces[nFaces++] = Tri{f.c, f.a, v};
    }
    glorp_free(faces);
}

// Randomly permutes vertex labels so DFS never sees trivial topological orderings.
void permuteGraph(int32_t n, EdgeBuilder &eb, uint64_t seed, SimpleGraph &out) {
    int32_t *perm = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(n) * sizeof(int32_t)));
    for (int32_t i = 0; i < n; i++) perm[i] = i;
    uint64_t rng = seed;
    for (int32_t i = n - 1; i > 0; i--) {
        int32_t j = static_cast<int32_t>(glorp_splitmix64(&rng) % static_cast<uint64_t>(i + 1));
        int32_t t = perm[i]; perm[i] = perm[j]; perm[j] = t;
    }
    for (int32_t i = 0; i < eb.count; i++) {
        eb.buf[i].u = perm[eb.buf[i].u];
        eb.buf[i].v = perm[eb.buf[i].v];
    }
    glorp_free(perm);
    out.init(n, eb.buf, eb.count);
}

// Builds a W x H triangulated grid (strictly planar).
void buildTriangulatedGrid(int32_t W, int32_t H, EdgeBuilder &eb) {
    for (int32_t r = 0; r < H; r++) {
        for (int32_t c = 0; c < W; c++) {
            int32_t u = r * W + c;
            if (c + 1 < W) eb.add(u, u + 1);
            if (r + 1 < H) eb.add(u, u + W);
            if (r + 1 < H && c + 1 < W) {
                if (((r + c) & 1) == 0) eb.add(u, (r + 1) * W + (c + 1));
                else eb.add(r * W + (c + 1), (r + 1) * W + c);
            }
        }
    }
}

} // namespace

void buildCorpusCase(int32_t idx, GraphCase &out) {
    out.id = idx;
    EdgeBuilder eb;

    switch (idx) {
    case 0: {
        // Classic K_5 (non-planar, exact K5 witness)
        out.expectedPlanar = false;
        eb.init(16);
        for (int32_t i = 0; i < 5; i++)
            for (int32_t j = i + 1; j < 5; j++)
                eb.add(i, j);
        permuteGraph(5, eb, 0x1001ULL, out.graph);
        break;
    }
    case 1: {
        // Classic K_{3,3} (non-planar, exact K33 witness)
        out.expectedPlanar = false;
        eb.init(16);
        for (int32_t i = 0; i < 3; i++)
            for (int32_t j = 3; j < 6; j++)
                eb.add(i, j);
        permuteGraph(6, eb, 0x1002ULL, out.graph);
        break;
    }
    case 2: {
        // Petersen graph GP(5, 2) (10 vertices, 15 edges, non-planar K33 subdivision)
        out.expectedPlanar = false;
        eb.init(24);
        for (int32_t i = 0; i < 5; i++) {
            eb.add(i, (i + 1) % 5);
            eb.add(i, 5 + i);
            eb.add(5 + i, 5 + ((i + 2) % 5));
        }
        permuteGraph(10, eb, 0x1003ULL, out.graph);
        break;
    }
    case 3: {
        // Maximal planar Apollonian triangulation (256 vertices, 762 edges)
        out.expectedPlanar = true;
        int32_t n = 256;
        eb.init(3 * n);
        buildApollonianTriangulation(n, 0x2001ULL, eb);
        permuteGraph(n, eb, 0x2002ULL, out.graph);
        break;
    }
    case 4: {
        // Large maximal planar Apollonian triangulation (1200 vertices, 3594 edges)
        out.expectedPlanar = true;
        int32_t n = 1200;
        eb.init(3 * n);
        buildApollonianTriangulation(n, 0x3001ULL, eb);
        permuteGraph(n, eb, 0x3002ULL, out.graph);
        break;
    }
    case 5: {
        // 32x32 triangulated planar mesh (1024 vertices, 2945 edges)
        out.expectedPlanar = true;
        eb.init(3200);
        buildTriangulatedGrid(32, 32, eb);
        permuteGraph(32 * 32, eb, 0x4001ULL, out.graph);
        break;
    }
    case 6: {
        // Generalized Petersen GP(12, 5) (24 vertices, 36 edges, non-planar)
        out.expectedPlanar = false;
        eb.init(64);
        for (int32_t i = 0; i < 12; i++) {
            eb.add(i, (i + 1) % 12);
            eb.add(i, 12 + i);
            eb.add(12 + i, 12 + ((i + 5) % 12));
        }
        permuteGraph(24, eb, 0x5001ULL, out.graph);
        break;
    }
    case 7: {
        // Mobius Ladder M_20 (20 vertices, 30 edges, non-planar)
        out.expectedPlanar = false;
        int32_t n = 20;
        eb.init(64);
        for (int32_t i = 0; i < n; i++) {
            eb.add(i, (i + 1) % n);
            if (i < n / 2) eb.add(i, i + n / 2);
        }
        permuteGraph(n, eb, 0x6001ULL, out.graph);
        break;
    }
    case 8: {
        // 4D Hypercube Q_4 (16 vertices, 32 edges, non-planar)
        out.expectedPlanar = false;
        eb.init(64);
        for (int32_t u = 0; u < 16; u++) {
            for (int32_t b = 0; b < 4; b++) {
                int32_t v = u ^ (1 << b);
                if (u < v) eb.add(u, v);
            }
        }
        permuteGraph(16, eb, 0x7001ULL, out.graph);
        break;
    }
    case 9: {
        // Articulated multi-bicomp planar cactus: 24 triangular prisms & wheels chained by cut-vertices & bridges (480 vertices)
        out.expectedPlanar = true;
        int32_t blocks = 24;
        int32_t n = blocks * 20;
        eb.init(n * 3);
        for (int32_t b = 0; b < blocks; b++) {
            int32_t base = b * 20;
            // Nested prism (2 rings of 9 + hub + outer wheel)
            for (int32_t i = 0; i < 9; i++) {
                eb.add(base + i, base + ((i + 1) % 9));
                eb.add(base + 9 + i, base + 9 + ((i + 1) % 9));
                eb.add(base + i, base + 9 + i);
                eb.add(base + 18, base + i); // inner hub
            }
            // Bridge leaf & articulation link to next block
            eb.add(base + 9, base + 19);
            if (b + 1 < blocks) {
                eb.add(base + 19, (b + 1) * 20 + 9);
            }
        }
        permuteGraph(n, eb, 0x8001ULL, out.graph);
        break;
    }
    case 10: {
        // Disconnected planar multi-component graph: 4 Apollonian patches + 2 binary trees + isolated vertices (620 vertices)
        out.expectedPlanar = true;
        int32_t n = 620;
        eb.init(2000);
        // 4 separate Apollonian triangulations of 120 vertices each
        for (int32_t p = 0; p < 4; p++) {
            EdgeBuilder sub;
            sub.init(400);
            buildApollonianTriangulation(120, 0x9000ULL + static_cast<uint64_t>(p * 17), sub);
            int32_t off = p * 120;
            for (int32_t i = 0; i < sub.count; i++) {
                eb.add(off + sub.buf[i].u, off + sub.buf[i].v);
            }
            sub.destroy();
        }
        // Binary tree component (480..599)
        for (int32_t i = 1; i < 120; i++) {
            eb.add(480 + (i - 1) / 2, 480 + i);
        }
        // Vertices 600..619 stay isolated (tests isolated-vertex Euler handling)
        permuteGraph(n, eb, 0x9101ULL, out.graph);
        break;
    }
    case 11: {
        // Sabotaged planar triangulation (180 vertices + 1 hidden non-planar chord -> forces deep Kuratowski isolation!)
        out.expectedPlanar = false;
        int32_t n = 180;
        eb.init(3 * n + 8);
        buildApollonianTriangulation(n, 0xA001ULL, eb);
        // Any edge added to a maximal planar triangulation (3n-6 edges) makes it non-planar!
        // Find a non-adjacent pair and add 1 single chord.
        uint64_t rng = 0xA002ULL;
        for (int32_t tries = 0; tries < 500; tries++) {
            int32_t u = static_cast<int32_t>(glorp_splitmix64(&rng) % static_cast<uint64_t>(n));
            int32_t v = static_cast<int32_t>(glorp_splitmix64(&rng) % static_cast<uint64_t>(n));
            if (u != v) {
                int32_t before = eb.count;
                eb.addUnique(u, v);
                if (eb.count > before) break;
            }
        }
        permuteGraph(n, eb, 0xA003ULL, out.graph);
        break;
    }
    case 12: {
        // Toroidal 10x10 wrap-around grid (100 vertices, 200 edges, non-planar genus-1)
        out.expectedPlanar = false;
        int32_t W = 10, H = 10;
        eb.init(256);
        for (int32_t r = 0; r < H; r++) {
            for (int32_t c = 0; c < W; c++) {
                int32_t u = r * W + c;
                eb.addUnique(u, r * W + ((c + 1) % W));
                eb.addUnique(u, ((r + 1) % H) * W + c);
            }
        }
        permuteGraph(W * H, eb, 0xB001ULL, out.graph);
        break;
    }
    case 13: {
        // Nested cylindrical prism lattice (planar, 600 vertices = 30 rings x 20)
        out.expectedPlanar = true;
        int32_t rings = 30, per = 20;
        int32_t n = rings * per;
        eb.init(n * 3);
        for (int32_t r = 0; r < rings; r++) {
            for (int32_t c = 0; c < per; c++) {
                int32_t u = r * per + c;
                eb.add(u, r * per + ((c + 1) % per));
                if (r + 1 < rings) {
                    eb.add(u, (r + 1) * per + c);
                    if ((r & 1) == 0) eb.add(u, (r + 1) * per + ((c + 1) % per));
                }
            }
        }
        permuteGraph(n, eb, 0xC001ULL, out.graph);
        break;
    }
    case 14: {
        // Halin graph: complete binary tree (511 vertices) with cycle connecting all 256 leaves (strictly planar!)
        out.expectedPlanar = true;
        int32_t n = 511;
        eb.init(1024);
        for (int32_t i = 1; i < n; i++) {
            eb.add((i - 1) / 2, i);
        }
        for (int32_t i = 255; i < 510; i++) {
            eb.add(i, i + 1);
        }
        eb.add(510, 255);
        permuteGraph(n, eb, 0xD001ULL, out.graph);
        break;
    }
    case 15: {
        // Hidden subdivided K_5 embedded inside a 240-vertex planar grid (non-planar!)
        out.expectedPlanar = false;
        int32_t W = 15, H = 16;
        int32_t n = W * H;
        eb.init(900);
        buildTriangulatedGrid(W, H, eb);
        // Inject 3 cross-grid teleport chords creating a topological K_5 / K_{3,3} minor
        eb.addUnique(1 * W + 1, 13 * W + 13);
        eb.addUnique(1 * W + 13, 13 * W + 1);
        eb.addUnique(7 * W + 1, 7 * W + 13);
        permuteGraph(n, eb, 0xE001ULL, out.graph);
        break;
    }
    case 16: {
        // Subdivided K_5 with variable-length paths (45 vertices, 50 edges -> exact K_5 Kuratowski witness!)
        out.expectedPlanar = false;
        int32_t nextV = 5;
        eb.init(64);
        int32_t lengths[10] = {3, 4, 2, 5, 3, 4, 2, 5, 4, 3};
        int32_t idxE = 0;
        for (int32_t i = 0; i < 5; i++) {
            for (int32_t j = i + 1; j < 5; j++) {
                int32_t len = lengths[idxE++];
                int32_t prev = i;
                for (int32_t k = 0; k < len; k++) {
                    int32_t cur = nextV++;
                    eb.add(prev, cur);
                    prev = cur;
                }
                eb.add(prev, j);
            }
        }
        // Attach planar whiskers to branch vertices to test Kuratowski pruning
        for (int32_t i = 0; i < 5; i++) {
            int32_t w1 = nextV++;
            int32_t w2 = nextV++;
            eb.add(i, w1);
            eb.add(w1, w2);
            eb.add(w2, i);
        }
        permuteGraph(nextV, eb, 0xF001ULL, out.graph);
        break;
    }
    default: {
        // Large 1500-vertex maximal planar Apollonian network (4494 edges)
        out.expectedPlanar = true;
        int32_t n = 1500;
        eb.init(3 * n);
        buildApollonianTriangulation(n, 0x17001ULL, eb);
        permuteGraph(n, eb, 0x17002ULL, out.graph);
        break;
    }
    }

    eb.destroy();
}

} // namespace bm
