import sellmeier, aspheric

type
  LensPrescription* = object
    nameId*: int32
    epd*: float64        # entrance pupil diameter (mm)
    numSurfs*: int32
    surfs*: array[16, OpticalSurface]

proc mkSph(r, d, ap: float64, g: GlassId): OpticalSurface =
  let c = if r == 0.0: 0.0 else: 1.0 / r
  OpticalSurface(curvature: c, conic: 0.0, a4: 0.0, a6: 0.0, a8: 0.0, thickness: d, semiAp: ap, glass: g)

proc mkAsph(r, k, a4, a6, a8, d, ap: float64, g: GlassId): OpticalSurface =
  let c = if r == 0.0: 0.0 else: 1.0 / r
  OpticalSurface(curvature: c, conic: k, a4: a4, a6: a6, a8: a8, thickness: d, semiAp: ap, glass: g)

proc paraxialBackFocal*(lens: var LensPrescription, lambdaUm: float64): float64 =
  # Trace paraxial marginal ray at small height y = 0.01 mm, angle u = 0
  var y = 0.01
  var nu = 0.0
  var nCurr = refractiveIndex(gidAir, lambdaUm)
  for i in 0 ..< int(lens.numSurfs):
    let s = lens.surfs[i]
    let nNext = refractiveIndex(s.glass, lambdaUm)
    let power = (nNext - nCurr) * s.curvature
    nu = nu - y * power
    y = y + s.thickness * (nu / nNext)
    nCurr = nNext
  let uFinal = nu / nCurr
  if abs(uFinal) < 1e-12:
    return 0.0
  return -y / uFinal

proc buildDoubleGauss*(): LensPrescription =
  # 6-element Double-Gauss 50mm f/2.0 photographic objective
  var lp = LensPrescription(nameId: 1, epd: 25.0, numSurfs: 11)
  lp.surfs[0]  = mkSph( 34.2,  6.2, 16.0, gidNLAK22)
  lp.surfs[1]  = mkSph(112.5,  0.4, 15.5, gidAir)
  lp.surfs[2]  = mkSph( 21.8,  7.4, 13.5, gidNLAK22)
  lp.surfs[3]  = mkSph( 56.0,  2.2, 12.0, gidNSF11)
  lp.surfs[4]  = mkSph( 14.9,  6.8, 10.2, gidAir)
  lp.surfs[5]  = mkSph(  0.0,  6.4,  9.5, gidAir) # Aperture Stop
  lp.surfs[6]  = mkSph(-15.4,  2.1, 10.5, gidNSF11)
  lp.surfs[7]  = mkSph( 48.0,  6.9, 12.5, gidNLAK22)
  lp.surfs[8]  = mkSph(-22.5,  0.4, 13.5, gidAir)
  lp.surfs[9]  = mkSph( 96.0,  5.0, 14.5, gidNBK7)
  lp.surfs[10] = mkSph(-42.0,  0.0, 14.5, gidAir)
  let bfl = paraxialBackFocal(lp, SpectralLinesUm[2])
  lp.surfs[10].thickness = bfl
  lp

proc buildApoTriplet*(): LensPrescription =
  # 4-element Apochromatic Fluorite Triplet + Fused Silica Flattener (f ~ 200 mm)
  var lp = LensPrescription(nameId: 2, epd: 44.0, numSurfs: 8)
  lp.surfs[0] = mkSph( 95.4,  8.5, 25.0, gidNFK51A)
  lp.surfs[1] = mkSph(-118.0, 1.2, 24.5, gidAir)
  lp.surfs[2] = mkSph(-112.0, 4.5, 24.0, gidNSF11)
  lp.surfs[3] = mkSph( 168.0, 1.8, 24.0, gidAir)
  lp.surfs[4] = mkSph( 104.5, 8.2, 24.0, gidCaF2)
  lp.surfs[5] = mkSph(-210.0, 118.0, 23.0, gidAir)
  lp.surfs[6] = mkSph(-52.0,  3.5, 16.0, gidFusedSilica)
  lp.surfs[7] = mkSph(-165.0, 0.0, 16.0, gidAir)
  let bfl = paraxialBackFocal(lp, SpectralLinesUm[2])
  lp.surfs[7].thickness = bfl
  lp

proc buildAsphericWide*(): LensPrescription =
  # 5-element Aspheric Wide-Angle Prime (conic + A4/A6/A8)
  var lp = LensPrescription(nameId: 3, epd: 18.0, numSurfs: 10)
  lp.surfs[0] = mkAsph( 28.5, -0.45, -1.2e-6,  2.1e-9, -3.5e-12, 3.2, 14.0, gidNBK7)
  lp.surfs[1] = mkAsph( 14.2, -0.18,  4.5e-6, -6.0e-9,  1.2e-11, 5.8, 11.5, gidAir)
  lp.surfs[2] = mkSph(-32.0, 2.4, 10.5, gidNSF11)
  lp.surfs[3] = mkSph( 19.5, 4.2, 10.0, gidNLAK22)
  lp.surfs[4] = mkSph(-26.0, 1.5, 10.0, gidAir)
  lp.surfs[5] = mkSph(  0.0, 3.2,  8.5, gidAir) # Stop
  lp.surfs[6] = mkAsph( 24.0, -0.25, -2.8e-6,  1.5e-9,  0.0,     4.8, 10.5, gidNLAK22)
  lp.surfs[7] = mkSph(-18.8, 2.0, 10.5, gidNSF11)
  lp.surfs[8] = mkAsph(-64.0,  0.10,  1.9e-6, -1.1e-9,  2.0e-12, 4.0, 11.5, gidNFK51A)
  lp.surfs[9] = mkAsph(-24.5, -0.32, -8.5e-7,  5.0e-10,  0.0,     0.0, 12.0, gidAir)
  let bfl = paraxialBackFocal(lp, SpectralLinesUm[2])
  lp.surfs[9].thickness = bfl
  lp
