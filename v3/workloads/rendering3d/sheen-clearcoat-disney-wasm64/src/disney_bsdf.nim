{.push checks: off.}

import bsdf_types

proc gtr1*(ndoth, alpha: float32): float32 {.inline.} =
  if alpha >= 1.0'f32: return INV_PI
  let a2 = alpha * alpha
  let t = 1.0'f32 + (a2 - 1.0'f32) * ndoth * ndoth
  (a2 - 1.0'f32) / (PI * lnF(a2) * t)

proc gtr2Aniso*(ndoth, hdotx, hdoty, ax, ay: float32): float32 {.inline.} =
  let x = hdotx / ax
  let y = hdoty / ay
  let d = x * x + y * y + ndoth * ndoth
  1.0'f32 / (PI * ax * ay * d * d)

proc smithGGXAniso*(ndotv, vdotx, vdoty, ax, ay: float32): float32 {.inline.} =
  let x = vdotx * ax
  let y = vdoty * ay
  let d = ndotv + sqrtF(x * x + y * y + ndotv * ndotv)
  if d <= 1e-8'f32: return 0.0'f32
  1.0'f32 / d

proc smithGGXIso*(ndotv, alphaG: float32): float32 {.inline.} =
  let a = alphaG * alphaG
  let b = ndotv * ndotv
  1.0'f32 / (ndotv + sqrtF(a + b - a * b))

# Estevez & Kulla (2017) "Production Friendly Microfacet Sheen BRDF" (Charlie)
proc charlieD*(ndoth, roughness: float32): float32 {.inline.} =
  let r = clampF(roughness, 0.02'f32, 1.0'f32)
  let invR = 1.0'f32 / r
  let cos2h = ndoth * ndoth
  let sin2h = clampF(1.0'f32 - cos2h, 1e-5'f32, 1.0'f32)
  (2.0'f32 + invR) * powF(sin2h, invR * 0.5'f32) * (0.5'f32 * INV_PI)

proc charlieLambdaL*(x, roughness: float32): float32 {.inline.} =
  let r = clampF(roughness, 0.02'f32, 1.0'f32)
  let t = 1.0'f32 - r
  let t2 = t * t
  let a = lerp(25.3245'f32, 21.5473'f32, t2)
  let b = lerp(3.32435'f32, 3.82987'f32, t2)
  let c = lerp(0.16801'f32, 0.19823'f32, t2)
  let d = lerp(-1.27393'f32, -1.97760'f32, t2)
  let e = lerp(-4.85967'f32, -4.32054'f32, t2)
  a / (1.0'f32 + b * powF(x, c)) + d * x + e

proc charlieLambda*(cosTheta, roughness: float32): float32 {.inline.} =
  if cosTheta < 0.5'f32:
    expF(charlieLambdaL(cosTheta, roughness))
  else:
    expF(2.0'f32 * charlieLambdaL(0.5'f32, roughness) - charlieLambdaL(1.0'f32 - cosTheta, roughness))

proc charlieV*(ndotl, ndotv, roughness: float32): float32 {.inline.} =
  let lv = charlieLambda(ndotv, roughness)
  let ll = charlieLambda(ndotl, roughness)
  let denom = 4.0'f32 * (ndotl + ndotv - ndotl * ndotv)
  let v = 1.0'f32 / (1.0'f32 + lv + ll)
  v / (if denom > 1e-4'f32: denom else: 1e-4'f32)

proc evalDisneyBSDF*(
  mat: DisneyMat,
  n, t, b, v, l: Vec3
): tuple[radiance: Vec3, specEnergy, sheenEnergy, coatEnergy: float32] =
  let ndotl = dot(n, l)
  let ndotv = dot(n, v)
  if ndotl <= 1e-5'f32 or ndotv <= 1e-5'f32:
    return (v3(0.0'f32, 0.0'f32, 0.0'f32), 0.0'f32, 0.0'f32, 0.0'f32)

  let h = norm(v + l)
  let ndoth = clampF(dot(n, h), 0.0'f32, 1.0'f32)
  let ldoth = clampF(dot(l, h), 0.0'f32, 1.0'f32)
  let hdotx = dot(h, t)
  let hdoty = dot(h, b)

  let cdlin = mat.baseColor
  let cdlum = 0.2126'f32 * cdlin.x + 0.7152'f32 * cdlin.y + 0.0722'f32 * cdlin.z
  let ctint = if cdlum > 1e-5'f32: cdlin * (1.0'f32 / cdlum) else: v3(1.0'f32, 1.0'f32, 1.0'f32)

  let cspec0 = lerpV3(
    lerpV3(v3(1.0'f32, 1.0'f32, 1.0'f32), ctint, mat.specularTint) * (mat.specular * 0.08'f32),
    cdlin,
    mat.metallic
  )
  let csheen = lerpV3(v3(1.0'f32, 1.0'f32, 1.0'f32), ctint, mat.sheenTint)

  # 1. Burley diffuse + Christensen-Burley subsurface wrap
  let fl = schlick(ndotl)
  let fv = schlick(ndotv)
  let fd90 = 0.5'f32 + 2.0'f32 * ldoth * ldoth * mat.roughness
  let fd = lerp(1.0'f32, fd90, fl) * lerp(1.0'f32, fd90, fv)

  let fss90 = ldoth * ldoth * mat.roughness
  let fss = lerp(1.0'f32, fss90, fl) * lerp(1.0'f32, fss90, fv)
  let ss = 1.25'f32 * (fss * (1.0'f32 / (ndotl + ndotv) - 0.5'f32) + 0.5'f32)
  let diffScalar = lerp(fd, ss, mat.subsurface) * INV_PI * (1.0'f32 - mat.metallic)

  # 2. Anisotropic GGX / GTR2 specular lobe
  let aspect = sqrtF(1.0'f32 - mat.anisotropic * 0.9'f32)
  let r2 = mat.roughness * mat.roughness
  let ax = clampF(r2 / aspect, 0.002'f32, 1.0'f32)
  let ay = clampF(r2 * aspect, 0.002'f32, 1.0'f32)
  let ds = gtr2Aniso(ndoth, hdotx, hdoty, ax, ay)
  let fh = schlick(ldoth)
  let fs = lerpV3(cspec0, v3(1.0'f32, 1.0'f32, 1.0'f32), fh)
  let gs = smithGGXAniso(ndotl, dot(l, t), dot(l, b), ax, ay) *
           smithGGXAniso(ndotv, dot(v, t), dot(v, b), ax, ay)
  let specTerm = fs * (ds * gs)

  # 3. Estevez-Kulla Charlie microfiber sheen lobe
  var sheenTerm = v3(0.0'f32, 0.0'f32, 0.0'f32)
  var sheenE = 0.0'f32
  if mat.sheen > 0.0'f32:
    let dc = charlieD(ndoth, mat.roughness)
    let vc = charlieV(ndotl, ndotv, mat.roughness)
    let w = mat.sheen * (1.0'f32 - mat.metallic) * dc * vc
    sheenTerm = csheen * w
    sheenE = w

  # 4. Dielectric clearcoat GTR1 lobe (IOR = 1.5 -> F0 = 0.04)
  var coatScalar = 0.0'f32
  if mat.clearcoat > 0.0'f32:
    let dr = gtr1(ndoth, lerp(0.1'f32, 0.001'f32, mat.clearcoatGloss))
    let fc = lerp(0.04'f32, 1.0'f32, fh)
    let gr = smithGGXIso(ndotl, 0.25'f32) * smithGGXIso(ndotv, 0.25'f32)
    coatScalar = 0.25'f32 * mat.clearcoat * gr * fc * dr

  let total = (cdlin * diffScalar + specTerm + sheenTerm + v3(coatScalar, coatScalar, coatScalar)) * ndotl
  let specE = (specTerm.x + specTerm.y + specTerm.z) * 0.333333'f32 * ndotl
  return (total, specE, sheenE * ndotl, coatScalar * ndotl)
