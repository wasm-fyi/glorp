import std/math
import solver

proc glorp_heap_reset() {.importc.}

var gWorld: World

proc fnv64(h, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc q64(v: float64, scale: float64): uint64 {.inline.} =
  let x = v * scale
  let r = if x >= 0.0: floor(x + 0.5) else: ceil(x - 0.5)
  cast[uint64](int64(r))

proc verifyKats(h: var uint64): bool =
  # KAT 1: Deeply penetrating box resting on ground must resolve overlap via pseudo-velocity
  # WITHOUT injecting artificial upward bounce into true velocity vy!
  gWorld.numBodies = 0
  gWorld.numContacts = 0
  gWorld.gravity = 9.81
  gWorld.baumgarte = 0.25
  gWorld.slop = 0.002

  let idx = gWorld.addBody(initBox(0.5, 0.5, 1.0, 0.0, 0.6, 0.0, 0.35)) # 0.15 penetration into y=0
  let yBefore = gWorld.bodies[idx].y
  let pseudoWork = gWorld.stepSplitImpulse(1.0 / 60.0, 12, 4)
  if pseudoWork <= 0.0:
    return false
  if gWorld.bodies[idx].y <= yBefore:
    return false # Must move upward out of ground
  if gWorld.bodies[idx].vy > 1e-4:
    return false # True velocity must NOT receive artificial Baumgarte bounce (naive would be ~2.2 m/s)!

  # Settle over 90 steps: should sit stably near y = 0.5 with ~0 kinetic energy
  for _ in 0 ..< 90:
    discard gWorld.stepSplitImpulse(1.0 / 60.0, 12, 4)
  if abs(gWorld.bodies[idx].y - 0.5) > 0.03:
    return false
  if abs(gWorld.bodies[idx].vy) > 0.25:
    return false

  h = fnv64(h, q64(gWorld.bodies[idx].y, 65536.0))
  h = fnv64(h, q64(pseudoWork, 65536.0))
  return true

proc benchmark(): uint64 {.exportc.} =
  glorp_heap_reset()
  var h = 14695981039346656037'u64

  if not verifyKats(h):
    return 0xDEAD0001'u64

  # Build a 5-level pyramid stack of 15 boxes + 1 heavy striker box
  gWorld.numBodies = 0
  gWorld.numContacts = 0
  gWorld.gravity = 9.81
  gWorld.baumgarte = 0.22
  gWorld.slop = 0.002

  let baseRows = 5
  for row in 0 ..< baseRows:
    let cols = baseRows - row
    let y = 0.48 + float64(row) * 0.96 # slight initial overlap to exercise split-impulse
    let startX = -0.55 * float64(cols - 1)
    for col in 0 ..< cols:
      let x = startX + float64(col) * 1.10
      discard gWorld.addBody(initBox(0.5, 0.48, 1.0, 0.05, 0.65, x, y))

  # Add a falling projectile block on top-left
  var striker = initBox(0.45, 0.45, 2.2, 0.1, 0.5, -3.2, 5.2)
  striker.vx = 4.2
  striker.vy = -1.5
  discard gWorld.addBody(striker)

  let dt = 1.0 / 120.0
  for step in 0 ..< 160:
    let pw = gWorld.stepSplitImpulse(dt, 10, 4)
    if (step and 7) == 0:
      h = fnv64(h, uint64(gWorld.numContacts))
      h = fnv64(h, q64(pw, 4096.0))

  for i in 0 ..< gWorld.numBodies:
    let b = gWorld.bodies[i]
    h = fnv64(h, q64(b.x, 65536.0))
    h = fnv64(h, q64(b.y, 65536.0))
    h = fnv64(h, q64(b.angle, 65536.0))
    h = fnv64(h, q64(b.vx, 65536.0))
    h = fnv64(h, q64(b.vy, 65536.0))

  result = h
