{.push checks: off.}

import mirtich
import mesh_gen

var gMesh: TriMesh

proc mix64(h, v: uint64): uint64 {.inline.} =
  var x = h xor v
  x *= 0x100000001b3'u64
  x = x xor (x shr 33)
  x *= 0xff51afd7ed558ccd'u64
  x = x xor (x shr 33)
  x

proc qVal(v, scale: float64): uint64 {.inline.} =
  let s = v * scale
  let q = if s >= 0.0: int64(s + 0.5) else: int64(s - 0.5)
  cast[uint64](q)

proc verifyMirtichPhysics(): uint64 =
  # 1. Exact box volume, COM, and principal moments under rigid rotation + translation
  let hx = 1.2; let hy = 0.7; let hz = 0.45
  let rho = 2.5
  buildBoxMesh(gMesh, hx, hy, hz)
  transformMesh(gMesh, [0.4, 0.7, 0.5], 0.92, [3.5, -2.1, 4.7])
  let mpBox = computeMassProperties(gMesh, rho)

  let expVol = 8.0 * hx * hy * hz
  let expMass = rho * expVol
  if cFabs(mpBox.volume - expVol) > 1e-9:
    return 0xDEAD000700000010'u64
  if cFabs(mpBox.com[0] - 3.5) > 1e-9 or cFabs(mpBox.com[1] + 2.1) > 1e-9 or cFabs(mpBox.com[2] - 4.7) > 1e-9:
    return 0xDEAD000700000011'u64

  # Principal moments of box sorted: I_z, I_y, I_x
  let iA = (expMass / 12.0) * (4.0 * hz * hz + 4.0 * hy * hy) # smallest? hx=1.2, hy=0.7, hz=0.45 -> hy^2+hz^2 smallest -> Ixx!
  let iB = (expMass / 12.0) * (4.0 * hx * hx + 4.0 * hz * hz)
  let iC = (expMass / 12.0) * (4.0 * hx * hx + 4.0 * hy * hy)
  if cFabs(mpBox.principal[0] - iA) > 1e-7 or
     cFabs(mpBox.principal[1] - iB) > 1e-7 or
     cFabs(mpBox.principal[2] - iC) > 1e-7:
    return 0xDEAD000700000012'u64

  # 2. Regular icosahedron (isotropic inertia tensor: I1 == I2 == I3)
  buildIcosahedronMesh(gMesh, 1.5)
  transformMesh(gMesh, [1.0, -0.3, 0.2], 0.4, [-1.0, 2.0, 0.5])
  let mpIco = computeMassProperties(gMesh, 1.0)
  if cFabs(mpIco.principal[2] - mpIco.principal[0]) > 1e-7:
    return 0xDEAD000700000020'u64

  # 3. Torus exact analytic volume: V = 2 * pi^2 * R * r^2 (converges with fine tessellation)
  let majR = 1.6; let minR = 0.45
  buildTorusMesh(gMesh, majR, minR, 32, 24)
  let mpTor = computeMassProperties(gMesh, 1.0)
  let expTorVol = 2.0 * PI * PI * majR * minR * minR
  if cFabs(mpTor.volume - expTorVol) / expTorVol > 0.025:
    return 0xDEAD000700000030'u64
  # Triangle inequality for principal moments: I1 + I2 > I3
  if mpTor.principal[0] + mpTor.principal[1] <= mpTor.principal[2]:
    return 0xDEAD000700000031'u64

  0'u64

proc hashProps(h: uint64, mp: MassProperties): uint64 =
  var acc = mix64(h, qVal(mp.volume, 1e6))
  acc = mix64(acc, qVal(mp.mass, 1e6))
  for i in 0 ..< 3:
    acc = mix64(acc, qVal(mp.com[i], 1e6))
    acc = mix64(acc, qVal(mp.principal[i], 1e5))
    for j in 0 ..< 3:
      acc = mix64(acc, qVal(mp.inertia[i][j], 1e5))
  acc

proc benchmark(): uint64 {.exportc.} =
  glorpHeapReset()

  let err = verifyMirtichPhysics()
  if err != 0'u64:
    return err

  var checksum = 0xcbf29ce484222325'u64

  # Evaluate Mirtich divergence-theorem mass properties across 24 diverse closed polyhedral meshes:
  # twisted tapered prisms, tori, oriented boxes, and icosahedra.
  for idx in 0 ..< 24:
    let k = idx mod 4
    let fIdx = float64(idx)
    if k == 0:
      buildPrismMesh(gMesh, 6 + int32(idx and 7), 0.9 + 0.05 * fIdx, 0.4 + 0.03 * fIdx, 1.1, 0.25 * fIdx)
    elif k == 1:
      buildTorusMesh(gMesh, 1.2 + 0.04 * fIdx, 0.35 + 0.01 * fIdx, 20, 14)
    elif k == 2:
      buildBoxMesh(gMesh, 0.5 + 0.06 * fIdx, 0.8 + 0.02 * fIdx, 0.3 + 0.03 * fIdx)
    else:
      buildIcosahedronMesh(gMesh, 0.8 + 0.05 * fIdx)

    transformMesh(
      gMesh,
      [0.3 + 0.1 * fIdx, 0.9, -0.4 + 0.05 * fIdx],
      0.27 * fIdx,
      [0.5 * cSin(fIdx), -0.4 * cCos(fIdx), 0.3 * fIdx]
    )
    let density = 1.2 + 0.35 * float64(idx mod 5)
    let mp = computeMassProperties(gMesh, density)
    checksum = hashProps(checksum, mp)

  checksum
