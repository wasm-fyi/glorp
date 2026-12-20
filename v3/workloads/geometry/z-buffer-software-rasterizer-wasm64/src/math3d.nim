{.push checks: off.}

proc cSinf*(x: float32): float32 {.importc: "sinf", header: "<math.h>".}
proc cCosf*(x: float32): float32 {.importc: "cosf", header: "<math.h>".}
proc cTanf*(x: float64): float64 {.importc: "tan", header: "<math.h>".}
proc cSqrtf*(x: float32): float32 {.importc: "sqrtf", header: "<math.h>".}

type
  Vec2f* = object
    x*, y*: float32

  Vec3f* = object
    x*, y*, z*: float32

  Vec4f* = object
    x*, y*, z*, w*: float32

  Mat4f* = object
    m*: array[16, float32] # column-major: col*4 + row

proc vec3*(x, y, z: float32): Vec3f {.inline.} =
  Vec3f(x: x, y: y, z: z)

proc `+`*(a, b: Vec3f): Vec3f {.inline.} =
  vec3(a.x + b.x, a.y + b.y, a.z + b.z)

proc `-`*(a, b: Vec3f): Vec3f {.inline.} =
  vec3(a.x - b.x, a.y - b.y, a.z - b.z)

proc `*`*(a: Vec3f, s: float32): Vec3f {.inline.} =
  vec3(a.x * s, a.y * s, a.z * s)

proc dot*(a, b: Vec3f): float32 {.inline.} =
  a.x * b.x + a.y * b.y + a.z * b.z

proc cross*(a, b: Vec3f): Vec3f {.inline.} =
  vec3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)

proc normalize*(a: Vec3f): Vec3f {.inline.} =
  let len2 = dot(a, a)
  if len2 < 1e-12'f32:
    return vec3(0.0'f32, 0.0'f32, 1.0'f32)
  let inv = 1.0'f32 / cSqrtf(len2)
  a * inv

proc mat4Identity*(): Mat4f =
  for i in 0 ..< 16:
    result.m[i] = 0.0'f32
  result.m[0] = 1.0'f32
  result.m[5] = 1.0'f32
  result.m[10] = 1.0'f32
  result.m[15] = 1.0'f32

proc mat4Mul*(a, b: Mat4f): Mat4f =
  for col in 0 ..< 4:
    for row in 0 ..< 4:
      var s = 0.0'f32
      for k in 0 ..< 4:
        s += a.m[k * 4 + row] * b.m[col * 4 + k]
      result.m[col * 4 + row] = s

proc mulVec4*(m: Mat4f, v: Vec4f): Vec4f {.inline.} =
  Vec4f(
    x: m.m[0] * v.x + m.m[4] * v.y + m.m[8] * v.z + m.m[12] * v.w,
    y: m.m[1] * v.x + m.m[5] * v.y + m.m[9] * v.z + m.m[13] * v.w,
    z: m.m[2] * v.x + m.m[6] * v.y + m.m[10] * v.z + m.m[14] * v.w,
    w: m.m[3] * v.x + m.m[7] * v.y + m.m[11] * v.z + m.m[15] * v.w
  )

proc mat4Translate*(tx, ty, tz: float32): Mat4f =
  result = mat4Identity()
  result.m[12] = tx
  result.m[13] = ty
  result.m[14] = tz

proc mat4RotateY*(angle: float32): Mat4f =
  result = mat4Identity()
  let c = cCosf(angle)
  let s = cSinf(angle)
  result.m[0] = c
  result.m[2] = -s
  result.m[8] = s
  result.m[10] = c

proc mat4RotateX*(angle: float32): Mat4f =
  result = mat4Identity()
  let c = cCosf(angle)
  let s = cSinf(angle)
  result.m[5] = c
  result.m[6] = s
  result.m[9] = -s
  result.m[10] = c

proc mat4Perspective*(fovY, aspect, nearZ, farZ: float32): Mat4f =
  let f = float32(1.0 / cTanf(float64(fovY) * 0.5))
  let nf = 1.0'f32 / (nearZ - farZ)
  for i in 0 ..< 16:
    result.m[i] = 0.0'f32
  result.m[0] = f / aspect
  result.m[5] = f
  result.m[10] = (farZ + nearZ) * nf
  result.m[11] = -1.0'f32
  result.m[14] = (2.0'f32 * farZ * nearZ) * nf

proc mat4LookAt*(eye, target, up: Vec3f): Mat4f =
  let f = normalize(target - eye)
  let s = normalize(cross(f, up))
  let u = cross(s, f)
  result = mat4Identity()
  result.m[0] = s.x
  result.m[4] = s.y
  result.m[8] = s.z
  result.m[1] = u.x
  result.m[5] = u.y
  result.m[9] = u.z
  result.m[2] = -f.x
  result.m[6] = -f.y
  result.m[10] = -f.z
  result.m[12] = -dot(s, eye)
  result.m[13] = -dot(u, eye)
  result.m[14] = dot(f, eye)
