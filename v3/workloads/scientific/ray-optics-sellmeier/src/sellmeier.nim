# Schott / Ohara optical glass Sellmeier dispersion model:
#   n^2(lambda) = 1 + B1*L/(L - C1) + B2*L/(L - C2) + B3*L/(L - C3), L = lambda^2 (um^2)

proc sqrt*(x: float64): float64 {.importc: "sqrt", header: "<math.h>".}
proc sin*(x: float64): float64 {.importc: "sin", header: "<math.h>".}
proc cos*(x: float64): float64 {.importc: "cos", header: "<math.h>".}

type
  GlassId* = enum
    gidAir
    gidNBK7
    gidNSF11
    gidNLAK22
    gidNFK51A
    gidCaF2
    gidFusedSilica

  SellmeierCoeffs* = object
    b1*, b2*, b3*: float64
    c1*, c2*, c3*: float64

const GlassCatalog*: array[GlassId, SellmeierCoeffs] = [
  # Air (constant ~1.000277)
  SellmeierCoeffs(b1: 0.0, b2: 0.0, b3: 0.0, c1: 0.0, c2: 0.0, c3: 0.0),
  # N-BK7 (Schott)
  SellmeierCoeffs(
    b1: 1.03961212, b2: 0.231792344, b3: 1.01046945,
    c1: 0.00600069867, c2: 0.0200179144, c3: 103.560653
  ),
  # N-SF11 (Schott)
  SellmeierCoeffs(
    b1: 1.73759695, b2: 0.313747346, b3: 1.89878101,
    c1: 0.013188707, c2: 0.0623068142, c3: 155.23629
  ),
  # N-LAK22 (Schott)
  SellmeierCoeffs(
    b1: 1.14229781, b2: 0.535138441, b3: 1.04088385,
    c1: 0.00585778594, c2: 0.0198946181, c3: 100.834017
  ),
  # N-FK51A (Schott)
  SellmeierCoeffs(
    b1: 0.971247817, b2: 0.216901417, b3: 0.904651666,
    c1: 0.00472301995, c2: 0.0153575612, c3: 168.68133
  ),
  # CaF2 Calcium Fluoride
  SellmeierCoeffs(
    b1: 0.5675888, b2: 0.4710914, b3: 3.8484723,
    c1: 0.002526430, c2: 0.010078333, c3: 1200.5560
  ),
  # Fused Silica (SiO2)
  SellmeierCoeffs(
    b1: 0.6961663, b2: 0.4079426, b3: 0.8974794,
    c1: 0.004679148, c2: 0.013512063, c3: 97.934003
  ),
]

# Fraunhofer spectral lines in micrometers: g, F, d, C, r
const SpectralLinesUm*: array[5, float64] = [
  0.4358343, # g-line (435.8 nm)
  0.4861327, # F-line (486.1 nm)
  0.5875618, # d-line (587.6 nm)
  0.6562725, # C-line (656.3 nm)
  0.7065188, # r-line (706.5 nm)
]

proc refractiveIndex*(gid: GlassId, lambdaUm: float64): float64 =
  if gid == gidAir:
    return 1.000277
  let g = GlassCatalog[gid]
  let l2 = lambdaUm * lambdaUm
  let n2 = 1.0 +
    (g.b1 * l2) / (l2 - g.c1) +
    (g.b2 * l2) / (l2 - g.c2) +
    (g.b3 * l2) / (l2 - g.c3)
  sqrt(n2)
