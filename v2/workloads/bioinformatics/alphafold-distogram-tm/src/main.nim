{.push checks: off.}

import std/math
import kabsch

proc glorp_heap_reset() {.importc.}
proc NimMain() {.importc.}

var gNimInited = false

proc splitMix64(state: var uint64): uint64 {.inline.} =
  state += 0x9e3779b97f4a7c15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  return z xor (z shr 31)

proc fnv1a64(h: uint64, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc synthProteinBackbone(n: int, seed: uint64): ProteinChain =
  var rng = seed
  result.chainId = uint32(seed and 0xFFFF'u64)
  result.coords = newSeq[Vec4](n)

  # Realistic protein CA backbone trace alternating alpha-helices, beta-strands, and loops
  var x = 0.0
  var y = 0.0
  var z = 0.0
  var heading = 0.25
  var pitch = 0.10

  for i in 0..<n:
    let seg = (i div 16) mod 3
    let r = float64(splitMix64(rng) and 0xFFFF'u64) / 65535.0 - 0.5
    if seg == 0:
      # Alpha helix (~3.6 residues/turn, 1.5A rise, 2.3A radius)
      let theta = float64(i) * 1.74532925
      let dx = 2.3 * cos(theta) - 2.3 * cos(theta - 1.74532925)
      let dy = 2.3 * sin(theta) - 2.3 * sin(theta - 1.74532925)
      let dz = 1.52
      let stepNorm = sqrt(dx * dx + dy * dy + dz * dz)
      let scale = 3.8 / max(stepNorm, 1e-6)
      x += dx * scale + r * 0.15
      y += dy * scale + r * 0.15
      z += dz * scale
    elif seg == 1:
      # Beta strand pleat (~3.3A rise, zig-zag)
      let sign = if (i and 1) == 0: 1.0 else: -1.0
      heading += 0.04 + r * 0.05
      x += 3.3 * cos(heading) + 0.35 * sign
      y += 3.3 * sin(heading) - 0.35 * sign
      z += 1.2 * sign + r * 0.2
    else:
      # Flexible loop turn
      heading += 0.42 + r * 0.25
      pitch += 0.28 * cos(float64(i) * 0.5)
      x += 3.8 * cos(heading) * cos(pitch)
      y += 3.8 * sin(heading) * cos(pitch)
      z += 3.8 * sin(pitch)

    result.coords[i] = Vec4(x: float32(x), y: float32(y), z: float32(z), w: 0.0'f32)

proc perturbAndTransform(src: ProteinChain, seed: uint64, noiseAmp: float64, hingeAmp: float64): ProteinChain =
  var rng = seed
  let n = src.coords.len
  result.chainId = src.chainId xor 0xA5A5'u32
  result.coords = newSeq[Vec4](n)

  # Deterministic SE(3) rotation from Euler angles
  let a = float64((splitMix64(rng) and 0xFFFF'u64)) * (6.283185307 / 65535.0)
  let b = float64((splitMix64(rng) and 0xFFFF'u64)) * (3.141592653 / 65535.0) - 1.57
  let g = float64((splitMix64(rng) and 0xFFFF'u64)) * (6.283185307 / 65535.0)

  let ca = cos(a); let sa = sin(a)
  let cb = cos(b); let sb = sin(b)
  let cg = cos(g); let sg = sin(g)

  let r00 = ca * cb
  let r01 = ca * sb * sg - sa * cg
  let r02 = ca * sb * cg + sa * sg
  let r10 = sa * cb
  let r11 = sa * sb * sg + ca * cg
  let r12 = sa * sb * cg - ca * sg
  let r20 = -sb
  let r21 = cb * sg
  let r22 = cb * cg

  let tx = 14.25
  let ty = -8.75
  let tz = 21.50

  for i in 0..<n:
    var px = float64(src.coords[i].x)
    var py = float64(src.coords[i].y)
    var pz = float64(src.coords[i].z)

    # Simulate domain hinge shift on second half of protein
    if i > (n div 2):
      px += hingeAmp * sin(float64(i) * 0.08)
      py += hingeAmp * 0.6 * cos(float64(i) * 0.06)

    let nx = (float64(splitMix64(rng) and 0xFFFF'u64) / 65535.0 - 0.5) * 2.0 * noiseAmp
    let ny = (float64(splitMix64(rng) and 0xFFFF'u64) / 65535.0 - 0.5) * 2.0 * noiseAmp
    let nz = (float64(splitMix64(rng) and 0xFFFF'u64) / 65535.0 - 0.5) * 2.0 * noiseAmp

    let rx = r00 * px + r01 * py + r02 * pz + tx + nx
    let ry = r10 * px + r11 * py + r12 * pz + ty + ny
    let rz = r20 * px + r21 * py + r22 * pz + tz + nz
    result.coords[i] = Vec4(x: float32(rx), y: float32(ry), z: float32(rz), w: 0.0'f32)

proc benchmark*(): uint64 {.exportc.} =
  glorp_heap_reset()
  if not gNimInited:
    NimMain()
    gNimInited = true
  var h = 14695981039346656037'u64

  const lengths = [96, 128, 160, 192, 224, 256]
  const noises = [0.35, 0.75, 1.40, 2.20, 0.90, 3.10]
  const hinges = [0.0, 0.4, 1.8, 3.5, 0.8, 5.2]

  for idx in 0..<lengths.len:
    let target = synthProteinBackbone(lengths[idx], 0xAF3D000000000001'u64 + uint64(idx) * 0x9E3779B97F4A7C15'u64)
    let model = perturbAndTransform(target, 0xDEADBEEF12345678'u64 xor uint64(idx * 1337), noises[idx], hinges[idx])

    let rep = alignAndScore(model, target)
    if rep.tmScore <= 0.0'f32 or rep.tmScore > 1.001'f32 or rep.rotDet < 0.9'f32:
      return 0xDEAD0000'u64 or uint64(idx)

    var scores {.align(16).}: array[4, float32] = [
      rep.rmsd * 1000.0'f32,
      rep.tmScore * 100000.0'f32,
      rep.gdtTs * 100000.0'f32,
      rep.lddt * 100000.0'f32
    ]
    var quant {.align(16).}: array[4, int32]
    kabsch_quantize_scores_i32(addr scores[0], addr quant[0])
    for k in 0..<4:
      h = fnv1a64(h, uint64(uint32(quant[k])))

  return h
