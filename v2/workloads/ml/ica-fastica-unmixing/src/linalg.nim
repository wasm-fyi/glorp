{.push checks: off.}

proc sqrtf(x: float32): float32 {.importc, header: "<math.h>".}
proc fabsf(x: float32): float32 {.importc, header: "<math.h>".}

proc matmulCC*(A, B: openArray[float32], Cmat: var openArray[float32], n: int) =
  for i in 0 ..< n:
    for j in 0 ..< n:
      var acc = 0.0'f32
      for k in 0 ..< n:
        acc += A[i * n + k] * B[k * n + j]
      Cmat[i * n + j] = acc

proc matmulCT*(A, B: openArray[float32], Cmat: var openArray[float32], n: int) =
  # Computes Cmat = A * B^T
  for i in 0 ..< n:
    for j in 0 ..< n:
      var acc = 0.0'f32
      for k in 0 ..< n:
        acc += A[i * n + k] * B[j * n + k]
      Cmat[i * n + j] = acc

# Symmetric Jacobi eigendecomposition for n x n matrix A (stored flat row-major).
# Produces eigenvalues `eigvals` and orthogonal eigenvectors in columns of `V`.
proc jacobiEigen*(A_in: openArray[float32], V: var openArray[float32], eigvals: var openArray[float32], n: int) =
  var A = newSeq[float32](n * n)
  for i in 0 ..< n * n:
    A[i] = A_in[i]
  for i in 0 ..< n:
    for j in 0 ..< n:
      V[i * n + j] = if i == j: 1.0'f32 else: 0.0'f32

  for sweep in 0 ..< 48:
    var maxOff = 0.0'f32
    var p = 0
    var q = 1
    for i in 0 ..< n:
      for j in (i + 1) ..< n:
        let v = fabsf(A[i * n + j])
        if v > maxOff:
          maxOff = v
          p = i
          q = j
    if maxOff < 1e-7'f32:
      break

    let app = A[p * n + p]
    let aqq = A[q * n + q]
    let apq = A[p * n + q]
    let tau = (aqq - app) / (2.0'f32 * apq)
    let t = if tau >= 0.0'f32:
      1.0'f32 / (tau + sqrtf(1.0'f32 + tau * tau))
    else:
      -1.0'f32 / (-tau + sqrtf(1.0'f32 + tau * tau))
    let c = 1.0'f32 / sqrtf(1.0'f32 + t * t)
    let s = t * c

    A[p * n + p] = app - t * apq
    A[q * n + q] = aqq + t * apq
    A[p * n + q] = 0.0'f32
    A[q * n + p] = 0.0'f32

    for r in 0 ..< n:
      if r != p and r != q:
        let arp = A[r * n + p]
        let arq = A[r * n + q]
        A[r * n + p] = c * arp - s * arq
        A[p * n + r] = A[r * n + p]
        A[r * n + q] = s * arp + c * arq
        A[q * n + r] = A[r * n + q]

    for r in 0 ..< n:
      let vrp = V[r * n + p]
      let vrq = V[r * n + q]
      V[r * n + p] = c * vrp - s * vrq
      V[r * n + q] = s * vrp + c * vrq

  for i in 0 ..< n:
    eigvals[i] = A[i * n + i]

# Computes M^{-1/2} = V * diag(1 / sqrt(max(eig, eps))) * V^T
proc symmetricInvSqrt*(M: openArray[float32], invSqrt: var openArray[float32], n: int) =
  var V = newSeq[float32](n * n)
  var eig = newSeq[float32](n)
  jacobiEigen(M, V, eig, n)

  var invS = newSeq[float32](n)
  for k in 0 ..< n:
    let ev = if eig[k] > 1e-6'f32: eig[k] else: 1e-6'f32
    invS[k] = 1.0'f32 / sqrtf(ev)

  for i in 0 ..< n:
    for j in 0 ..< n:
      var acc = 0.0'f32
      for k in 0 ..< n:
        acc += V[i * n + k] * invS[k] * V[j * n + k]
      invSqrt[i * n + j] = acc
