import {
  MAT_STRIDE,
  MAT_TMP,
  MAT_V,
  VEC_EIG,
  matCopy,
  matOff,
  matSetIdentity,
  matSymmetrize,
  matZero,
} from "./linalg";

// Cyclic Jacobi symmetric eigendecomposition + PSD cone projection:
//   Input matrix `src` (symmetric n x n) -> output `dst = Pi_{S_+}(src)`
// Note: MAT_V stores eigenvectors as ROWS (`v_k` in row `k`) so inner loops
// over columns are contiguous `f64x2` SIMD!
export function projectPsdCone(dst: usize, src: usize, n: i32): f64 {
  matCopy(MAT_TMP, src, n);
  matSymmetrize(MAT_TMP, n);
  matSetIdentity(MAT_V, n);

  const n2 = (n + 1) & ~1;

  // Compute initial off-diagonal Frobenius norm squared
  for (let sweep: i32 = 0; sweep < 18; sweep++) {
    let offSq: f64 = 0.0;
    for (let p: i32 = 0; p < n; p++) {
      for (let q: i32 = p + 1; q < n; q++) {
        const a_pq = load<f64>(MAT_TMP + matOff(p, q));
        offSq += a_pq * a_pq;
      }
    }
    if (offSq < 1e-18) break;

    const thresh: f64 = sweep < 4 ? 0.2 * Math.sqrt(offSq) / <f64>(n * n) : 0.0;

    for (let p: i32 = 0; p < n - 1; p++) {
      for (let q: i32 = p + 1; q < n; q++) {
        const a_pq = load<f64>(MAT_TMP + matOff(p, q));
        const abs_pq = Math.abs(a_pq);
        if (abs_pq <= 1e-15 || (sweep < 4 && abs_pq < thresh)) continue;

        const a_pp = load<f64>(MAT_TMP + matOff(p, p));
        const a_qq = load<f64>(MAT_TMP + matOff(q, q));
        const tau = (a_qq - a_pp) / (2.0 * a_pq);
        const t = tau >= 0.0
          ? 1.0 / (tau + Math.sqrt(1.0 + tau * tau))
          : -1.0 / (-tau + Math.sqrt(1.0 + tau * tau));
        const c = 1.0 / Math.sqrt(1.0 + t * t);
        const s = t * c;

        // Update diagonal entries and zero (p, q)
        store<f64>(MAT_TMP + matOff(p, p), a_pp - t * a_pq);
        store<f64>(MAT_TMP + matOff(q, q), a_qq + t * a_pq);
        store<f64>(MAT_TMP + matOff(p, q), 0.0);
        store<f64>(MAT_TMP + matOff(q, p), 0.0);

        // Update rows/cols r != p, q
        for (let r: i32 = 0; r < n; r++) {
          if (r == p || r == q) continue;
          const a_rp = load<f64>(MAT_TMP + matOff(r, p));
          const a_rq = load<f64>(MAT_TMP + matOff(r, q));
          const np = c * a_rp - s * a_rq;
          const nq = s * a_rp + c * a_rq;
          store<f64>(MAT_TMP + matOff(r, p), np);
          store<f64>(MAT_TMP + matOff(p, r), np);
          store<f64>(MAT_TMP + matOff(r, q), nq);
          store<f64>(MAT_TMP + matOff(q, r), nq);
        }

        // Rotate eigenvector rows p and q in MAT_V using f64x2 SIMD
        const vp_base = MAT_V + (<usize>(p * MAT_STRIDE) << 3);
        const vq_base = MAT_V + (<usize>(q * MAT_STRIDE) << 3);
        const vc = f64x2.splat(c);
        const vs = f64x2.splat(s);
        for (let k: i32 = 0; k < n2; k += 2) {
          const off = <usize>k << 3;
          const vp = v128.load(vp_base + off);
          const vq = v128.load(vq_base + off);
          v128.store(vp_base + off, f64x2.sub(f64x2.mul(vc, vp), f64x2.mul(vs, vq)));
          v128.store(vq_base + off, f64x2.add(f64x2.mul(vs, vp), f64x2.mul(vc, vq)));
        }
      }
    }
  }

  // Extract eigenvalues and reconstruct dst = sum_{lambda_k > 0} lambda_k * v_k * v_k^T
  matZero(dst, n);
  let tracePos: f64 = 0.0;
  for (let k: i32 = 0; k < n; k++) {
    const lam = load<f64>(MAT_TMP + matOff(k, k));
    store<f64>(VEC_EIG + (<usize>k << 3), lam);
    if (lam > 1e-12) {
      tracePos += lam;
      const vk_base = MAT_V + (<usize>(k * MAT_STRIDE) << 3);
      for (let i: i32 = 0; i < n; i++) {
        const scale = lam * load<f64>(vk_base + (<usize>i << 3));
        if (Math.abs(scale) < 1e-15) continue;
        const vscale = f64x2.splat(scale);
        const dst_row = dst + (<usize>(i * MAT_STRIDE) << 3);
        for (let j: i32 = 0; j < n2; j += 2) {
          const off = <usize>j << 3;
          const cur = v128.load(dst_row + off);
          const vj = v128.load(vk_base + off);
          v128.store(dst_row + off, f64x2.add(cur, f64x2.mul(vscale, vj)));
        }
      }
    }
  }
  return tracePos;
}
