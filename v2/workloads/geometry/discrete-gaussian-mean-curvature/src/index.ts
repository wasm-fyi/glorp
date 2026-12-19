import "./abort";
import {
  MeshBuffers,
  buildSphereMesh,
  buildTorusMesh,
  buildEggboxPatch,
} from "./mesh_gen";
import { CurvatureWorkspace, estimateCurvature } from "./curvature";

// Allocated once; every benchmark() invocation resets and overwrites all elements
const gMesh = new MeshBuffers();
const gWS = new CurvatureWorkspace();

@inline
function fnv1a64(h: u64, v: u64): u64 {
  let x = h;
  let w = v;
  for (let i: i32 = 0; i < 8; i++) {
    x = (x ^ (w & 0xff)) * 1099511628211;
    w >>= 8;
  }
  return x;
}

@inline
function quantize(v: f64): u64 {
  return (i64(v * 10000.0)) as u64;
}

export function benchmark(): u64 {
  let h: u64 = 14695981039346656037;
  const fourPi: f64 = 12.566370614359172954;

  // 1. Subdivided icosphere (R = 5.0): verify Gauss-Bonnet sum = 4*pi and K = 1/25 = 0.04
  for (let subdiv: i32 = 2; subdiv <= 3; subdiv++) {
    buildSphereMesh(gMesh, subdiv, 5.0);
    const s = estimateCurvature(gMesh, gWS);
    if (Math.abs(s.totalDeficit - fourPi) > 1e-4) {
      return 0xDEAD1000 | (subdiv as u64);
    }
    h = fnv1a64(h, quantize(s.totalDeficit));
    h = fnv1a64(h, quantize(s.totalArea));
    h = fnv1a64(h, quantize(s.meanGaussK));
    h = fnv1a64(h, quantize(s.meanAbsH));
    h = fnv1a64(h, quantize(s.maxK1));
    h = fnv1a64(h, quantize(s.minK2));
  }

  // 2. Torus (R = 8.0, r = 3.0): verify Gauss-Bonnet sum = 0 (genus 1)
  buildTorusMesh(gMesh, 36, 24, 8.0, 3.0);
  const st = estimateCurvature(gMesh, gWS);
  if (Math.abs(st.totalDeficit) > 1e-4) {
    return 0xDEAD2000;
  }
  h = fnv1a64(h, quantize(st.totalArea));
  h = fnv1a64(h, quantize(st.meanAbsH));
  h = fnv1a64(h, quantize(st.maxK1));
  h = fnv1a64(h, quantize(st.minK2));
  for (let i: i32 = 0; i < gMesh.nv; i += 7) {
    h = fnv1a64(h, quantize(gWS.k1[i]));
    h = fnv1a64(h, quantize(gWS.k2[i]));
  }

  // 3. Open hyperbolic/elliptic eggbox patch (32 x 32)
  buildEggboxPatch(gMesh, 32, 32, 1.4);
  const se = estimateCurvature(gMesh, gWS);
  h = fnv1a64(h, quantize(se.totalDeficit));
  h = fnv1a64(h, quantize(se.totalArea));
  h = fnv1a64(h, quantize(se.meanGaussK));
  h = fnv1a64(h, quantize(se.meanAbsH));
  for (let i: i32 = 0; i < gMesh.nv; i += 11) {
    h = fnv1a64(h, quantize(gWS.gaussK[i]));
    h = fnv1a64(h, quantize(gWS.meanH[i]));
  }

  return h;
}
