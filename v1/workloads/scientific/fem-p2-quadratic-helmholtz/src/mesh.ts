import { getF64, getI32, setF64, setI32, setU8 } from "./mem";
import { dPhiDeta, dPhiDxi, evalP2Triangle, TRI_QP, triEta, triXi } from "./quadrature";

export const MAX_NODES: i32 = 1024;
export const MAX_TRIS: i32 = 512;
export const MAX_BEDGES: i32 = 64;

export const nodeX: usize = memory.data(MAX_NODES * 8);
export const nodeY: usize = memory.data(MAX_NODES * 8);
export const nodeIsInner: usize = memory.data(MAX_NODES);

export const triNodes: usize = memory.data(MAX_TRIS * 6 * 4);
export const innerEdges: usize = memory.data(MAX_BEDGES * 3 * 4);
export const outerEdges: usize = memory.data(MAX_BEDGES * 3 * 4);

export let numNodes: i32 = 0;
export let numTris: i32 = 0;
export let numInnerEdges: i32 = 0;
export let numOuterEdges: i32 = 0;
export let meshOuterR: f64 = 3.0;

@inline
function scattererRadius(theta: f64, a0: f64, shapeKind: i32): f64 {
  if (shapeKind == 0) return a0;
  return a0 * (1.0 + 0.16 * Math.cos(2.0 * theta) + 0.07 * Math.sin(3.0 * theta));
}

export function buildCurvedAnnularMesh(
  nr: i32,
  nt: i32,
  a0: f64,
  rExt: f64,
  shapeKind: i32
): bool {
  const nr2: i32 = 2 * nr + 1;
  const nt2: i32 = 2 * nt;

  numNodes = nr2 * nt2;
  numTris = 2 * nr * nt;
  numInnerEdges = nt;
  numOuterEdges = nt;
  meshOuterR = rExt;

  if (numNodes > MAX_NODES || numTris > MAX_TRIS || nt > MAX_BEDGES) return false;

  const twoPi: f64 = 2.0 * Math.PI;
  for (let ir: i32 = 0; ir < nr2; ir++) {
    const s: f64 = <f64>ir / <f64>(2 * nr);
    for (let it: i32 = 0; it < nt2; it++) {
      const idx: i32 = ir * nt2 + it;
      const theta: f64 = twoPi * <f64>it / <f64>nt2;
      const rIn: f64 = scattererRadius(theta, a0, shapeKind);
      const r: f64 = (1.0 - s) * rIn + s * rExt;
      setF64(nodeX, idx, r * Math.cos(theta));
      setF64(nodeY, idx, r * Math.sin(theta));
      setU8(nodeIsInner, idx, ir == 0 ? 1 : 0);
    }
  }

  let tIdx: i32 = 0;
  for (let jr: i32 = 0; jr < nr; jr++) {
    const ir0: i32 = 2 * jr;
    for (let jt: i32 = 0; jt < nt; jt++) {
      const it0: i32 = 2 * jt;
      const it1: i32 = (it0 + 1) % nt2;
      const it2: i32 = (it0 + 2) % nt2;

      const a: i32 = ir0 * nt2 + it0;
      const b: i32 = (ir0 + 2) * nt2 + it0;
      const c: i32 = (ir0 + 2) * nt2 + it2;
      const d: i32 = ir0 * nt2 + it2;

      const mAB: i32 = (ir0 + 1) * nt2 + it0;
      const mBC: i32 = (ir0 + 2) * nt2 + it1;
      const mAC: i32 = (ir0 + 1) * nt2 + it1;
      const mCD: i32 = (ir0 + 1) * nt2 + it2;
      const mDA: i32 = ir0 * nt2 + it1;

      const o1: i32 = tIdx * 6;
      setI32(triNodes, o1 + 0, a);
      setI32(triNodes, o1 + 1, b);
      setI32(triNodes, o1 + 2, c);
      setI32(triNodes, o1 + 3, mAB);
      setI32(triNodes, o1 + 4, mBC);
      setI32(triNodes, o1 + 5, mAC);
      tIdx++;

      const o2: i32 = tIdx * 6;
      setI32(triNodes, o2 + 0, a);
      setI32(triNodes, o2 + 1, c);
      setI32(triNodes, o2 + 2, d);
      setI32(triNodes, o2 + 3, mAC);
      setI32(triNodes, o2 + 4, mCD);
      setI32(triNodes, o2 + 5, mDA);
      tIdx++;
    }
  }

  for (let jt: i32 = 0; jt < nt; jt++) {
    const it0: i32 = 2 * jt;
    const it1: i32 = (it0 + 1) % nt2;
    const it2: i32 = (it0 + 2) % nt2;

    const ie: i32 = jt * 3;
    setI32(innerEdges, ie + 0, it0);
    setI32(innerEdges, ie + 1, it2);
    setI32(innerEdges, ie + 2, it1);

    const baseOut: i32 = (nr2 - 1) * nt2;
    setI32(outerEdges, ie + 0, baseOut + it0);
    setI32(outerEdges, ie + 1, baseOut + it2);
    setI32(outerEdges, ie + 2, baseOut + it1);
  }

  for (let e: i32 = 0; e < numTris; e++) {
    const base: i32 = e * 6;
    for (let qp: i32 = 0; qp < TRI_QP; qp++) {
      evalP2Triangle(getF64(triXi, qp), getF64(triEta, qp));
      let dxDxi: f64 = 0.0;
      let dxDeta: f64 = 0.0;
      let dyDxi: f64 = 0.0;
      let dyDeta: f64 = 0.0;
      for (let a: i32 = 0; a < 6; a++) {
        const nid: i32 = getI32(triNodes, base + a);
        const x: f64 = getF64(nodeX, nid);
        const y: f64 = getF64(nodeY, nid);
        dxDxi += x * getF64(dPhiDxi, a);
        dxDeta += x * getF64(dPhiDeta, a);
        dyDxi += y * getF64(dPhiDxi, a);
        dyDeta += y * getF64(dPhiDeta, a);
      }
      const detJ: f64 = dxDxi * dyDeta - dxDeta * dyDxi;
      if (detJ <= 1e-12) return false;
    }
  }

  return true;
}
