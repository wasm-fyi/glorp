{.push checks: off.}

import vec3

# Symmetric 4x4 Garland-Heckbert error quadric stored as 10 unique entries:
# [ a2, ab, ac, ad, b2, bc, bd, c2, cd, d2 ]
# Plus 2 padding floats for 12x float64 (6x v128 vectorizable additions).
type
  Quadric* = object
    c*: array[12, float64]

proc zeroQuadric*(): Quadric {.inline.} =
  var q: Quadric
  for i in 0 ..< 12:
    q.c[i] = 0.0
  q

proc fromPlane*(a, b, c, d, weight: float64): Quadric {.inline.} =
  var q: Quadric
  q.c[0] = a * a * weight
  q.c[1] = a * b * weight
  q.c[2] = a * c * weight
  q.c[3] = a * d * weight
  q.c[4] = b * b * weight
  q.c[5] = b * c * weight
  q.c[6] = b * d * weight
  q.c[7] = c * c * weight
  q.c[8] = c * d * weight
  q.c[9] = d * d * weight
  q.c[10] = 0.0
  q.c[11] = 0.0
  q

proc addQuadric*(q1, q2: Quadric): Quadric {.inline.} =
  var res: Quadric
  for i in 0 ..< 12:
    res.c[i] = q1.c[i] + q2.c[i]
  res

proc addInPlace*(dst: var Quadric, src: Quadric) {.inline.} =
  for i in 0 ..< 12:
    dst.c[i] += src.c[i]

proc evalQuadric*(q: Quadric, v: Vec3): float64 {.inline.} =
  let x = v.x
  let y = v.y
  let z = v.z
  let err = q.c[0] * x * x +
            2.0 * q.c[1] * x * y +
            2.0 * q.c[2] * x * z +
            2.0 * q.c[3] * x +
            q.c[4] * y * y +
            2.0 * q.c[5] * y * z +
            2.0 * q.c[6] * y +
            q.c[7] * z * z +
            2.0 * q.c[8] * z +
            q.c[9]
  if err < 0.0: 0.0 else: err

proc det3(a00, a01, a02, a10, a11, a12, a20, a21, a22: float64): float64 {.inline.} =
  a00 * (a11 * a22 - a12 * a21) -
  a01 * (a10 * a22 - a12 * a20) +
  a02 * (a10 * a21 - a11 * a20)

proc optimalPlacement*(q: Quadric, v1, v2: Vec3): tuple[pos: Vec3, cost: float64] =
  let a00 = q.c[0]; let a01 = q.c[1]; let a02 = q.c[2]; let b0 = -q.c[3]
  let a11 = q.c[4]; let a12 = q.c[5]; let b1 = -q.c[6]
  let a22 = q.c[7]; let b2 = -q.c[8]

  let d = det3(a00, a01, a02, a01, a11, a12, a02, a12, a22)
  let trace = a00 + a11 + a22
  if (if d < 0.0: -d else: d) > 1.0e-8 * (trace * trace * trace + 1.0e-12):
    let invD = 1.0 / d
    let x = det3(b0, a01, a02, b1, a11, a12, b2, a12, a22) * invD
    let y = det3(a00, b0, a02, a01, b1, a12, a02, b2, a22) * invD
    let z = det3(a00, a01, b0, a01, a11, b1, a02, a12, b2) * invD
    let cand = v3(x, y, z)
    # Guard against wild extrapolation on near-planar configurations
    let edgeLen2 = lenSq(v2 - v1)
    let mid = (v1 + v2) * 0.5
    if lenSq(cand - mid) <= 4.0 * edgeLen2 + 1.0e-4:
      return (cand, evalQuadric(q, cand))

  # Fallback: minimum error along endpoints and midpoint
  let c1 = evalQuadric(q, v1)
  let c2 = evalQuadric(q, v2)
  let vm = (v1 + v2) * 0.5
  let cm = evalQuadric(q, vm)
  if c1 <= c2 and c1 <= cm:
    (v1, c1)
  elif c2 <= cm:
    (v2, c2)
  else:
    (vm, cm)
