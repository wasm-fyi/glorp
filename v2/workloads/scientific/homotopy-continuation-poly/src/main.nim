import complex_la, poly_system, homotopy_tracker

proc glorp_heap_reset() {.importc.}

proc fnv1a64(h, v: uint64): uint64 {.inline.} =
  var x = h
  var w = v
  for _ in 0 ..< 8:
    x = (x xor (w and 0xFF'u64)) * 1099511628211'u64
    w = w shr 8
  x

proc quantizeF64(x, scale: float64): uint64 {.inline.} =
  let s = x * scale
  let r = if s >= 0.0: int64(s + 0.5) else: int64(s - 0.5)
  cast[uint64](r)

proc buildQuadrics3D(): PolySystem =
  ## 3 coupled quadric surfaces (Bezout = 8 paths, generic 8 isolated complex roots)
  PolySystem(
    nVars: 3,
    eqs: @[
      makePoly([term(1.0, 2, 0, 0), term(1.8, 0, 2, 0), term(0.9, 0, 0, 2), term(0.25, 1, 1, 0), term(-3.6)]),
      makePoly([term(2.1, 2, 0, 0), term(-1.2, 0, 2, 0), term(0.7, 0, 0, 2), term(0.18, 0, 1, 1), term(-1.4)]),
      makePoly([term(0.4, 2, 0, 0), term(0.3, 0, 2, 0), term(1.5, 0, 0, 2), term(0.65, 1, 0, 1), term(-0.35, 0, 1, 0), term(-1.85)])
    ]
  )

proc buildKatsura4(): PolySystem =
  ## Katsura-4 magnetic lattice correlation system (1 linear + 3 quadratic -> 8 Bezout paths)
  PolySystem(
    nVars: 4,
    eqs: @[
      makePoly([term(1.0, 1, 0, 0, 0), term(2.0, 0, 1, 0, 0), term(2.0, 0, 0, 1, 0), term(2.0, 0, 0, 0, 1), term(-1.0)]),
      makePoly([term(1.0, 2, 0, 0, 0), term(2.0, 0, 2, 0, 0), term(2.0, 0, 0, 2, 0), term(2.0, 0, 0, 0, 2), term(-1.0, 1, 0, 0, 0)]),
      makePoly([term(2.0, 1, 1, 0, 0), term(2.0, 0, 1, 1, 0), term(2.0, 0, 0, 1, 1), term(-1.0, 0, 1, 0, 0)]),
      makePoly([term(2.0, 1, 0, 1, 0), term(1.0, 0, 2, 0, 0), term(2.0, 0, 1, 0, 1), term(-1.0, 0, 0, 1, 0)])
    ]
  )

proc buildBivariateQuartic(): PolySystem =
  ## Coupled degree-(4,4) bivariate intersection (16 Bezout paths)
  PolySystem(
    nVars: 2,
    eqs: @[
      makePoly([term(1.0, 4, 0), term(0.6, 2, 2), term(0.8, 0, 4), term(-1.9, 2, 0), term(-1.2, 0, 2), term(0.25, 1, 1), term(0.45)]),
      makePoly([term(0.7, 4, 0), term(-1.1, 2, 2), term(1.0, 0, 4), term(0.35, 3, 0), term(-0.95, 2, 0), term(-1.55, 0, 2), term(0.32)])
    ]
  )

proc buildKinematics3D(): PolySystem =
  ## Coupled degree-(2,2,3) spherical-cubic kinematics system (12 Bezout paths)
  PolySystem(
    nVars: 3,
    eqs: @[
      makePoly([term(1.0, 2, 0, 0), term(1.0, 0, 2, 0), term(1.0, 0, 0, 2), term(-2.25)]),
      makePoly([term(1.0, 2, 0, 0), term(-1.4, 1, 0, 0), term(1.2, 0, 2, 0), term(0.8, 0, 0, 2), term(0.3, 0, 1, 1), term(-1.6)]),
      makePoly([term(0.5, 3, 0, 0), term(1.0, 1, 1, 1), term(-0.7, 0, 2, 1), term(0.4, 0, 0, 2), term(-0.55, 1, 0, 0), term(0.28)])
    ]
  )

proc benchmark*(): uint64 {.exportc.} =
  glorp_heap_reset()
  var h = 14695981039346656037'u64

  let gamma = c64(0.8191520442889918, 0.573576436351046) # exp(i * 35 deg)
  let seeds = [
    c64(1.13, 0.41),
    c64(0.87, -0.63),
    c64(1.29, 0.27),
    c64(0.95, 0.74)
  ]

  let systems = [
    (buildQuadrics3D(), 8),
    (buildKatsura4(), 8),
    (buildBivariateQuartic(), 16),
    (buildKinematics3D(), 12)
  ]

  for sIdx in 0 ..< systems.len:
    let (sys, minExpectedRoots) = systems[sIdx]
    let rep = solvePolynomialSystem(sys, gamma, seeds)
    if rep.convergedPaths < minExpectedRoots or rep.distinctRoots < minExpectedRoots:
      return 0xDEAD0000'u64 or (uint64(sIdx) shl 16) or uint64(rep.distinctRoots)
    if rep.maxResidual > 1.0e-8:
      return 0xDEAD1000'u64 or uint64(sIdx)

    h = fnv1a64(h, uint64(rep.totalPaths))
    h = fnv1a64(h, uint64(rep.convergedPaths))
    h = fnv1a64(h, uint64(rep.distinctRoots))
    h = fnv1a64(h, uint64(rep.totalSteps))
    for rIdx in 0 ..< rep.roots.len:
      for v in 0 ..< sys.nVars:
        h = fnv1a64(h, quantizeF64(rep.roots[rIdx][v].re, 1.0e6))
        h = fnv1a64(h, quantizeF64(rep.roots[rIdx][v].im, 1.0e6))
  h
