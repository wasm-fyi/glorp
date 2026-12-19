{.push checks: off.}

proc c_sin*(x: float64): float64 {.importc: "sin", header: "<math.h>".}
proc c_cos*(x: float64): float64 {.importc: "cos", header: "<math.h>".}
proc c_exp*(x: float64): float64 {.importc: "exp", header: "<math.h>".}
proc c_sqrt*(x: float64): float64 {.importc: "sqrt", header: "<math.h>".}
proc c_fabs*(x: float64): float64 {.importc: "fabs", header: "<math.h>".}
proc c_atan2*(y, x: float64): float64 {.importc: "atan2", header: "<math.h>".}

const
  PI* = 3.14159265358979323846'f64
  TWO_PI* = 6.28318530717958647692'f64

type
  Vec3* = object
    x*, y*, z*: float64

  OrbitalElements* = object
    a*: float64     # semi-major axis
    e*: float64     # eccentricity
    inc*: float64   # inclination [rad]
    raan*: float64  # right ascension of ascending node [rad]
    argp*: float64  # argument of periapsis [rad]
    nu*: float64    # true anomaly [rad]

proc vec3*(x, y, z: float64): Vec3 {.inline.} =
  Vec3(x: x, y: y, z: z)

proc `+`*(a, b: Vec3): Vec3 {.inline.} =
  Vec3(x: a.x + b.x, y: a.y + b.y, z: a.z + b.z)

proc `-`*(a, b: Vec3): Vec3 {.inline.} =
  Vec3(x: a.x - b.x, y: a.y - b.y, z: a.z - b.z)

proc `*`*(s: float64; v: Vec3): Vec3 {.inline.} =
  Vec3(x: s * v.x, y: s * v.y, z: s * v.z)

proc dot*(a, b: Vec3): float64 {.inline.} =
  a.x * b.x + a.y * b.y + a.z * b.z

proc cross*(a, b: Vec3): Vec3 {.inline.} =
  Vec3(
    x: a.y * b.z - a.z * b.y,
    y: a.z * b.x - a.x * b.z,
    z: a.x * b.y - a.y * b.x
  )

proc norm2*(v: Vec3): float64 {.inline.} =
  v.x * v.x + v.y * v.y + v.z * v.z

proc norm*(v: Vec3): float64 {.inline.} =
  c_sqrt(v.x * v.x + v.y * v.y + v.z * v.z)

proc elementsToState*(el: OrbitalElements; mu: float64): tuple[r: Vec3, v: Vec3] =
  let p = el.a * (1.0 - el.e * el.e)
  let cNu = c_cos(el.nu)
  let sNu = c_sin(el.nu)
  let rMag = p / (1.0 + el.e * cNu)
  let rxP = rMag * cNu
  let ryP = rMag * sNu

  let fac = c_sqrt(mu / p)
  let vxP = -fac * sNu
  let vyP = fac * (el.e + cNu)

  let cO = c_cos(el.raan)
  let sO = c_sin(el.raan)
  let cW = c_cos(el.argp)
  let sW = c_sin(el.argp)
  let cI = c_cos(el.inc)
  let sI = c_sin(el.inc)

  # Perifocal PQW -> inertial ECI rotation matrix columns P and Q
  let px = cO * cW - sO * sW * cI
  let py = sO * cW + cO * sW * cI
  let pz = sW * sI

  let qx = -cO * sW - sO * cW * cI
  let qy = -sO * sW + cO * cW * cI
  let qz = cW * sI

  result.r = Vec3(
    x: px * rxP + qx * ryP,
    y: py * rxP + qy * ryP,
    z: pz * rxP + qz * ryP
  )
  result.v = Vec3(
    x: px * vxP + qx * vyP,
    y: py * vxP + qy * vyP,
    z: pz * vxP + qz * vyP
  )

proc computeInvariants*(r, v: Vec3; mu: float64): tuple[energy: float64, ecc: float64, hNorm: float64] =
  let rm = norm(r)
  let v2 = norm2(v)
  let energy = 0.5 * v2 - mu / rm
  let hVec = cross(r, v)
  let hNorm = norm(hVec)
  let rdotv = dot(r, v)
  let eVec = (1.0 / mu) * ((v2 - mu / rm) * r - rdotv * v)
  result = (energy: energy, ecc: norm(eVec), hNorm: hNorm)

{.pop.}
