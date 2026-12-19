{.push checks: off.}

import grid_map

const
  NUM_SEGMENTS* = 14
  NUM_PILLARS* = 6
  NUM_BEAMS* = 180
  NUM_POSES* = 64
  LIDAR_MAX_RANGE* = 12.0'f64
  LIDAR_FOV* = 1.5'f64 * PI       # 270 degree LiDAR
  LIDAR_ANGLE_MIN* = -0.75'f64 * PI
  LIDAR_ANGLE_INC* = LIDAR_FOV / float64(NUM_BEAMS - 1)

type
  WallSeg* = object
    x1*, y1*, x2*, y2*: float64

  Pillar* = object
    cx*, cy*, r*: float64

  RobotPose* = object
    x*, y*, theta*: float64

const
  # 20.48 m x 20.48 m indoor robotics testbed with outer perimeter, rooms, baffles, and angled walls
  WORLD_WALLS*: array[NUM_SEGMENTS, WallSeg] = [
    # Outer boundary (0.8 .. 19.68)
    WallSeg(x1: 0.8,  y1: 0.8,  x2: 19.68, y2: 0.8),
    WallSeg(x1: 19.68, y1: 0.8, x2: 19.68, y2: 19.68),
    WallSeg(x1: 19.68, y1: 19.68, x2: 0.8, y2: 19.68),
    WallSeg(x1: 0.8,  y1: 19.68, x2: 0.8,  y2: 0.8),
    # Central corridor partitions with doorways
    WallSeg(x1: 0.8,  y1: 7.2,  x2: 6.4,  y2: 7.2),
    WallSeg(x1: 9.2,  y1: 7.2,  x2: 14.8, y2: 7.2),
    WallSeg(x1: 5.6,  y1: 13.0, x2: 11.4, y2: 13.0),
    WallSeg(x1: 13.8, y1: 13.0, x2: 19.68, y2: 13.0),
    # Vertical room dividers
    WallSeg(x1: 6.4,  y1: 0.8,  x2: 6.4,  y2: 4.8),
    WallSeg(x1: 13.6, y1: 2.6,  x2: 13.6, y2: 7.2),
    WallSeg(x1: 11.4, y1: 13.0, x2: 11.4, y2: 17.4),
    # Angled reflector baffles
    WallSeg(x1: 2.4,  y1: 15.2, x2: 4.8,  y2: 17.8),
    WallSeg(x1: 15.6, y1: 8.6,  x2: 18.2, y2: 11.2),
    WallSeg(x1: 7.8,  y1: 8.8,  x2: 10.2, y2: 11.0)
  ]

  WORLD_PILLARS*: array[NUM_PILLARS, Pillar] = [
    Pillar(cx: 3.6,  cy: 4.0,  r: 0.65),
    Pillar(cx: 10.0, cy: 3.8,  r: 0.75),
    Pillar(cx: 16.4, cy: 4.2,  r: 0.60),
    Pillar(cx: 3.4,  cy: 10.2, r: 0.70),
    Pillar(cx: 16.2, cy: 16.4, r: 0.80),
    Pillar(cx: 7.8,  cy: 16.4, r: 0.55)
  ]

proc splitmix64*(state: var uint64): uint64 {.inline.} =
  state += 0x9e3779b97f4a7c15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  z xor (z shr 31)

proc uniform01(state: var uint64): float64 {.inline.} =
  let r = splitmix64(state) shr 11
  float64(r) * (1.0'f64 / 9007199254740992.0'f64)

proc raySegmentIntersect(ox, oy, dx, dy: float64; seg: WallSeg): float64 {.inline.} =
  let vx = seg.x2 - seg.x1
  let vy = seg.y2 - seg.y1
  let denom = dx * vy - dy * vx
  if fabs64(denom) < 1e-10:
    return LIDAR_MAX_RANGE + 1.0
  let qx = seg.x1 - ox
  let qy = seg.y1 - oy
  let t = (qx * vy - qy * vx) / denom
  let u = (qx * dy - qy * dx) / denom
  if t > 0.02 and u >= 0.0 and u <= 1.0:
    return t
  LIDAR_MAX_RANGE + 1.0

proc rayCircleIntersect(ox, oy, dx, dy: float64; p: Pillar): float64 {.inline.} =
  let fx = ox - p.cx
  let fy = oy - p.cy
  let b = 2.0 * (fx * dx + fy * dy)
  let c = fx * fx + fy * fy - p.r * p.r
  let disc = b * b - 4.0 * c
  if disc < 0.0:
    return LIDAR_MAX_RANGE + 1.0
  let s = sqrt64(disc)
  let t1 = (-b - s) * 0.5
  if t1 > 0.02:
    return t1
  let t2 = (-b + s) * 0.5
  if t2 > 0.02:
    return t2
  LIDAR_MAX_RANGE + 1.0

proc generatePose*(idx: int): RobotPose =
  ## Smooth multi-room exploration trajectory inside open corridors.
  let t = float64(idx) / float64(NUM_POSES - 1)
  if idx < 16:
    # West-to-east lower hall (y ~ 5.6 -> 2.4 -> 5.8)
    let u = float64(idx) / 15.0
    result.x = 2.0 + u * 15.4
    result.y = 5.4 - 1.4 * sin64(u * PI)
    result.theta = -0.3 + 0.6 * cos64(u * PI)
  elif idx < 32:
    # Through doorway at x=7.8, y=7.2 into central hall and east
    let u = float64(idx - 16) / 15.0
    result.x = 7.8 + u * 7.2
    result.y = 6.2 + u * 4.2 + 0.6 * sin64(u * 2.0 * PI)
    result.theta = 0.4 + 1.2 * sin64(u * PI)
  elif idx < 48:
    # Central hall west sweep & climb through doorway x=12.6, y=13.0
    let u = float64(idx - 32) / 15.0
    result.x = 14.4 - u * 9.8
    result.y = 10.6 + 1.0 * sin64(u * PI)
    result.theta = PI + 0.5 * cos64(u * 2.0 * PI)
  else:
    # Upper gallery loop
    let u = float64(idx - 48) / 15.0
    result.x = 12.6 + 4.4 * sin64(u * PI)
    result.y = 14.2 + u * 4.2
    result.theta = 0.5 * PI + 0.8 * cos64(u * PI)

proc simulateLidarScan*(pose: RobotPose; rng: var uint64; outRanges: var array[NUM_BEAMS, float64]) =
  for i in 0 ..< NUM_BEAMS:
    let ang = pose.theta + LIDAR_ANGLE_MIN + float64(i) * LIDAR_ANGLE_INC
    let dx = cos64(ang)
    let dy = sin64(ang)
    var best = LIDAR_MAX_RANGE
    for w in 0 ..< NUM_SEGMENTS:
      let t = raySegmentIntersect(pose.x, pose.y, dx, dy, WORLD_WALLS[w])
      if t < best: best = t
    for p in 0 ..< NUM_PILLARS:
      let t = rayCircleIntersect(pose.x, pose.y, dx, dy, WORLD_PILLARS[p])
      if t < best: best = t

    # Add realistic range noise (sum of 2 uniforms -> triangular noise +-0.04m)
    let n1 = uniform01(rng) - 0.5
    let n2 = uniform01(rng) - 0.5
    let uOutlier = uniform01(rng)
    if uOutlier < 0.025 and best > 2.0:
      # Spurious short dynamic obstacle echo (tests log-odds resilience!)
      best = 0.8 + 0.9 * uniform01(rng)
    elif uOutlier > 0.985:
      # Sensor dropout / specular miss
      best = LIDAR_MAX_RANGE
    elif best < LIDAR_MAX_RANGE:
      best += (n1 + n2) * 0.04
      if best < 0.1: best = 0.1
    outRanges[i] = best
