module mesh;

import mat3;

@nogc nothrow:

// Memory64 static capacities for large tetrahedral meshes
enum size_t MAX_NODES = 2048;
enum size_t MAX_DOFS  = MAX_NODES * 3;
enum size_t MAX_TETS  = 8192;

struct TetElement {
    uint[4] n;        // 4 vertex indices
    Mat3 dmInv;       // Rest-shape inverse D_m^{-1}
    double restVol;   // V_e > 0
    double mu;        // Lame shear modulus
    double lambda;    // Lame first parameter
}

struct TetMesh {
    size_t numNodes;
    size_t numTets;
    size_t numDofs;

    double[MAX_DOFS] x0;      // Rest positions
    double[MAX_DOFS] x;       // Current positions
    double[MAX_DOFS] v;       // Velocities
    double[MAX_DOFS] mass;    // Lumped nodal mass per DOF
    ubyte[MAX_NODES] pinned;  // 1 if Dirichlet-pinned

    TetElement[MAX_TETS] tets;
    Mat3[MAX_TETS] rotations; // Cached per-tet polar rotation R_e
}

private size_t gridIndex(size_t ix, size_t iy, size_t iz, size_t ny, size_t nz) {
    return (ix * ny + iy) * nz + iz;
}

private void addTet(ref TetMesh m, uint n0, uint n1, uint n2, uint n3,
                    double density, double youngs, double poisson) {
    Vec3 p0 = v3(m.x0[n0 * 3 + 0], m.x0[n0 * 3 + 1], m.x0[n0 * 3 + 2]);
    Vec3 p1 = v3(m.x0[n1 * 3 + 0], m.x0[n1 * 3 + 1], m.x0[n1 * 3 + 2]);
    Vec3 p2 = v3(m.x0[n2 * 3 + 0], m.x0[n2 * 3 + 1], m.x0[n2 * 3 + 2]);
    Vec3 p3 = v3(m.x0[n3 * 3 + 0], m.x0[n3 * 3 + 1], m.x0[n3 * 3 + 2]);

    Mat3 dm = mat3FromCols(v3Sub(p1, p0), v3Sub(p2, p0), v3Sub(p3, p0));
    double det = mat3Det(dm);
    if (det < 0.0) {
        // Flip winding so rest tetrahedron is positively oriented
        uint tmp = n2;
        n2 = n3;
        n3 = tmp;
        Vec3 tp = p2;
        p2 = p3;
        p3 = tp;
        dm = mat3FromCols(v3Sub(p1, p0), v3Sub(p2, p0), v3Sub(p3, p0));
        det = mat3Det(dm);
    }

    double vol = det / 6.0;
    size_t idx = m.numTets++;
    m.tets[idx].n[0] = n0;
    m.tets[idx].n[1] = n1;
    m.tets[idx].n[2] = n2;
    m.tets[idx].n[3] = n3;
    m.tets[idx].dmInv = mat3Inv(dm);
    m.tets[idx].restVol = vol;
    m.tets[idx].mu = youngs / (2.0 * (1.0 + poisson));
    m.tets[idx].lambda = (youngs * poisson) / ((1.0 + poisson) * (1.0 - 2.0 * poisson));
    m.rotations[idx] = mat3Identity();

    double quarterMass = 0.25 * density * vol;
    foreach (k; 0 .. 4) {
        size_t base = cast(size_t)m.tets[idx].n[k] * 3;
        m.mass[base + 0] += quarterMass;
        m.mass[base + 1] += quarterMass;
        m.mass[base + 2] += quarterMass;
    }
}

// Build a conforming 5-tet-per-hex heterogeneous soft-tissue beam/organ mesh.
// nx=12, ny=5, nz=5 hexes => 13*6*6 = 468 nodes, 12*5*5*5 = 1,500 tets (1,404 DOFs).
void buildSoftTissueMesh(ref TetMesh m, size_t nx, size_t ny, size_t nz,
                         double lx, double ly, double lz) {
    size_t vx = nx + 1;
    size_t vy = ny + 1;
    size_t vz = nz + 1;
    m.numNodes = vx * vy * vz;
    m.numDofs = m.numNodes * 3;
    m.numTets = 0;

    foreach (i; 0 .. m.numDofs) {
        m.mass[i] = 0.0;
        m.v[i] = 0.0;
    }
    foreach (i; 0 .. m.numNodes) {
        m.pinned[i] = 0;
    }

    double dx = lx / cast(double)nx;
    double dy = ly / cast(double)ny;
    double dz = lz / cast(double)nz;

    foreach (ix; 0 .. vx) {
        foreach (iy; 0 .. vy) {
            foreach (iz; 0 .. vz) {
                size_t nid = gridIndex(ix, iy, iz, vy, vz);
                // Slight organic curvature along Y/Z so rest geometry isn't trivially flat
                double u = cast(double)ix / cast(double)nx;
                double cy = (cast(double)iy - 0.5 * cast(double)ny) * dy;
                double cz = (cast(double)iz - 0.5 * cast(double)nz) * dz;
                double taper = 1.0 - 0.18 * u * u;
                double xPos = cast(double)ix * dx;
                double yPos = cy * taper + 0.65;
                double zPos = cz * taper;

                m.x0[nid * 3 + 0] = xPos;
                m.x0[nid * 3 + 1] = yPos;
                m.x0[nid * 3 + 2] = zPos;

                m.x[nid * 3 + 0] = xPos;
                m.x[nid * 3 + 1] = yPos;
                m.x[nid * 3 + 2] = zPos;

                // Pin the root face ix == 0 (cantilever soft-tissue attachment)
                if (ix == 0) {
                    m.pinned[nid] = 1;
                }
            }
        }
    }

    // Decompose each hex into 5 conforming tets with parity-alternating diagonals
    foreach (ix; 0 .. nx) {
        foreach (iy; 0 .. ny) {
            foreach (iz; 0 .. nz) {
                uint v000 = cast(uint)gridIndex(ix,     iy,     iz,     vy, vz);
                uint v100 = cast(uint)gridIndex(ix + 1, iy,     iz,     vy, vz);
                uint v010 = cast(uint)gridIndex(ix,     iy + 1, iz,     vy, vz);
                uint v110 = cast(uint)gridIndex(ix + 1, iy + 1, iz,     vy, vz);
                uint v001 = cast(uint)gridIndex(ix,     iy,     iz + 1, vy, vz);
                uint v101 = cast(uint)gridIndex(ix + 1, iy,     iz + 1, vy, vz);
                uint v011 = cast(uint)gridIndex(ix,     iy + 1, iz + 1, vy, vz);
                uint v111 = cast(uint)gridIndex(ix + 1, iy + 1, iz + 1, vy, vz);

                // Heterogeneous biological tissue: stiffer inner fascia core, softer outer tissue
                double ry = (cast(double)iy + 0.5) / cast(double)ny - 0.5;
                double rz = (cast(double)iz + 0.5) / cast(double)nz - 0.5;
                double r2 = ry * ry + rz * rz;
                double youngs = (r2 < 0.08) ? 5.5e4 : 2.6e4;
                double poisson = (r2 < 0.08) ? 0.38 : 0.42;
                double density = 1050.0;

                if (((ix + iy + iz) & 1) == 0) {
                    addTet(m, v000, v100, v110, v101, density, youngs, poisson);
                    addTet(m, v000, v110, v010, v011, density, youngs, poisson);
                    addTet(m, v000, v001, v101, v011, density, youngs, poisson);
                    addTet(m, v111, v110, v101, v011, density, youngs, poisson);
                    addTet(m, v000, v110, v101, v011, density, youngs, poisson);
                } else {
                    addTet(m, v100, v110, v010, v111, density, youngs, poisson);
                    addTet(m, v000, v100, v010, v001, density, youngs, poisson);
                    addTet(m, v100, v001, v101, v111, density, youngs, poisson);
                    addTet(m, v010, v001, v011, v111, density, youngs, poisson);
                    addTet(m, v100, v010, v001, v111, density, youngs, poisson);
                }
            }
        }
    }
}
