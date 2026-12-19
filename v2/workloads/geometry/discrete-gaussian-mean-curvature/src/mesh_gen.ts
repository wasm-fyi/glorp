export const MAX_VERTS: i32 = 2048;
export const MAX_TRIS: i32 = 4096;

export class MeshBuffers {
  nv: i32 = 0;
  nt: i32 = 0;
  isClosed: bool = true;

  vx: Float64Array = new Float64Array(MAX_VERTS);
  vy: Float64Array = new Float64Array(MAX_VERTS);
  vz: Float64Array = new Float64Array(MAX_VERTS);

  t0: Int32Array = new Int32Array(MAX_TRIS);
  t1: Int32Array = new Int32Array(MAX_TRIS);
  t2: Int32Array = new Int32Array(MAX_TRIS);

  isBnd: Uint8Array = new Uint8Array(MAX_VERTS);
}

// Build subdivided icosphere of radius R (subdiv=2 -> 162 verts, 320 tris; subdiv=3 -> 642 verts, 1280 tris)
export function buildSphereMesh(m: MeshBuffers, subdiv: i32, radius: f64): void {
  m.isClosed = true;
  memory.fill(m.isBnd.dataStart, 0, MAX_VERTS);

  const phi: f64 = (1.0 + Math.sqrt(5.0)) * 0.5;
  const baseV: f64[] = [
    -1, phi, 0,  1, phi, 0,  -1, -phi, 0,  1, -phi, 0,
     0, -1, phi, 0, 1, phi,   0, -1, -phi, 0, 1, -phi,
     phi, 0, -1, phi, 0, 1,  -phi, 0, -1, -phi, 0, 1,
  ];
  const baseT: i32[] = [
    0, 11, 5,  0, 5, 1,  0, 1, 7,  0, 7, 10, 0, 10, 11,
    1, 5, 9,   5, 11, 4, 11, 10, 2, 10, 7, 6, 7, 1, 8,
    3, 9, 4,   3, 4, 2,  3, 2, 6,  3, 6, 8,  3, 8, 9,
    4, 9, 5,   2, 4, 11, 6, 2, 10, 8, 6, 7,  9, 8, 1,
  ];

  for (let i: i32 = 0; i < 12; i++) {
    const x = baseV[i * 3];
    const y = baseV[i * 3 + 1];
    const z = baseV[i * 3 + 2];
    const inv = 1.0 / Math.sqrt(x * x + y * y + z * z);
    m.vx[i] = x * inv;
    m.vy[i] = y * inv;
    m.vz[i] = z * inv;
  }
  let nv: i32 = 12;
  let nt: i32 = 20;
  for (let i: i32 = 0; i < 20; i++) {
    m.t0[i] = baseT[i * 3];
    m.t1[i] = baseT[i * 3 + 1];
    m.t2[i] = baseT[i * 3 + 2];
  }

  const next0 = new Int32Array(MAX_TRIS);
  const next1 = new Int32Array(MAX_TRIS);
  const next2 = new Int32Array(MAX_TRIS);
  const edgeKeys = new Uint64Array(MAX_TRIS * 3);
  const edgeMids = new Int32Array(MAX_TRIS * 3);

  for (let s: i32 = 0; s < subdiv; s++) {
    let eCnt: i32 = 0;
    let nnt: i32 = 0;
    for (let t: i32 = 0; t < nt; t++) {
      const a = m.t0[t];
      const b = m.t1[t];
      const c = m.t2[t];

      let ab: i32 = -1;
      let bc: i32 = -1;
      let ca: i32 = -1;

      for (let e: i32 = 0; e < 3; e++) {
        const u = e == 0 ? a : (e == 1 ? b : c);
        const v = e == 0 ? b : (e == 1 ? c : a);
        const lo = u < v ? u : v;
        const hi = u < v ? v : u;
        const key: u64 = ((lo as u64) << 32) | (hi as u64);
        let found: i32 = -1;
        for (let k: i32 = 0; k < eCnt; k++) {
          if (edgeKeys[k] == key) {
            found = edgeMids[k];
            break;
          }
        }
        if (found < 0) {
          found = nv++;
          const mx = 0.5 * (m.vx[u] + m.vx[v]);
          const my = 0.5 * (m.vy[u] + m.vy[v]);
          const mz = 0.5 * (m.vz[u] + m.vz[v]);
          const inv = 1.0 / Math.sqrt(mx * mx + my * my + mz * mz);
          m.vx[found] = mx * inv;
          m.vy[found] = my * inv;
          m.vz[found] = mz * inv;
          edgeKeys[eCnt] = key;
          edgeMids[eCnt] = found;
          eCnt++;
        }
        if (e == 0) ab = found;
        else if (e == 1) bc = found;
        else ca = found;
      }

      next0[nnt] = a;  next1[nnt] = ab; next2[nnt] = ca; nnt++;
      next0[nnt] = b;  next1[nnt] = bc; next2[nnt] = ab; nnt++;
      next0[nnt] = c;  next1[nnt] = ca; next2[nnt] = bc; nnt++;
      next0[nnt] = ab; next1[nnt] = bc; next2[nnt] = ca; nnt++;
    }
    for (let t: i32 = 0; t < nnt; t++) {
      m.t0[t] = next0[t];
      m.t1[t] = next1[t];
      m.t2[t] = next2[t];
    }
    nt = nnt;
  }

  for (let i: i32 = 0; i < nv; i++) {
    m.vx[i] *= radius;
    m.vy[i] *= radius;
    m.vz[i] *= radius;
  }
  m.nv = nv;
  m.nt = nt;
}

export function buildTorusMesh(
  m: MeshBuffers,
  nu: i32,
  nvSeg: i32,
  R: f64,
  r: f64
): void {
  m.isClosed = true;
  memory.fill(m.isBnd.dataStart, 0, MAX_VERTS);
  const twoPi: f64 = 6.2831853071795864769;

  for (let i: i32 = 0; i < nu; i++) {
    const u = twoPi * ((i as f64) / (nu as f64));
    const cu = Math.cos(u);
    const su = Math.sin(u);
    for (let j: i32 = 0; j < nvSeg; j++) {
      const v = twoPi * ((j as f64) / (nvSeg as f64));
      const cv = Math.cos(v);
      const sv = Math.sin(v);
      const idx = i * nvSeg + j;
      m.vx[idx] = (R + r * cv) * cu;
      m.vy[idx] = (R + r * cv) * su;
      m.vz[idx] = r * sv;
    }
  }

  let t: i32 = 0;
  for (let i: i32 = 0; i < nu; i++) {
    const ni = (i + 1) % nu;
    for (let j: i32 = 0; j < nvSeg; j++) {
      const nj = (j + 1) % nvSeg;
      const a = i * nvSeg + j;
      const b = ni * nvSeg + j;
      const c = ni * nvSeg + nj;
      const d = i * nvSeg + nj;
      m.t0[t] = a; m.t1[t] = b; m.t2[t] = c; t++;
      m.t0[t] = a; m.t1[t] = c; m.t2[t] = d; t++;
    }
  }
  m.nv = nu * nvSeg;
  m.nt = t;
}

export function buildEggboxPatch(m: MeshBuffers, nx: i32, ny: i32, amp: f64): void {
  m.isClosed = false;
  memory.fill(m.isBnd.dataStart, 0, MAX_VERTS);

  for (let j: i32 = 0; j < ny; j++) {
    const v = ((j as f64) / ((ny - 1) as f64)) * 6.0 - 3.0;
    for (let i: i32 = 0; i < nx; i++) {
      const u = ((i as f64) / ((nx - 1) as f64)) * 6.0 - 3.0;
      const idx = j * nx + i;
      m.vx[idx] = u;
      m.vy[idx] = v;
      // Mixed positive/negative Gaussian curvature surface + slight shear for obtuse triangles
      m.vz[idx] = amp * Math.sin(u * 1.1) * Math.cos(v * 1.1) + 0.15 * (u * u - v * v);
      if (i == 0 || j == 0 || i == nx - 1 || j == ny - 1) {
        m.isBnd[idx] = 1;
      }
    }
  }

  let t: i32 = 0;
  for (let j: i32 = 0; j < ny - 1; j++) {
    for (let i: i32 = 0; i < nx - 1; i++) {
      const a = j * nx + i;
      const b = a + 1;
      const c = a + nx + 1;
      const d = a + nx;
      m.t0[t] = a; m.t1[t] = b; m.t2[t] = c; t++;
      m.t0[t] = a; m.t1[t] = c; m.t2[t] = d; t++;
    }
  }
  m.nv = nx * ny;
  m.nt = t;
}
