import complex_la

const MAX_VARS* = 4

type
  PolyTerm* = object
    coeff*: Complex64
    exps*: array[MAX_VARS, int]

  Poly* = object
    terms*: seq[PolyTerm]
    deg*: int

  PolySystem* = object
    nVars*: int
    eqs*: seq[Poly]

proc term*(c: Complex64, e0 = 0, e1 = 0, e2 = 0, e3 = 0): PolyTerm =
  PolyTerm(coeff: c, exps: [e0, e1, e2, e3])

proc term*(c: float64, e0 = 0, e1 = 0, e2 = 0, e3 = 0): PolyTerm =
  PolyTerm(coeff: c64(c, 0.0), exps: [e0, e1, e2, e3])

proc makePoly*(terms: openArray[PolyTerm]): Poly =
  var d = 0
  var s = newSeq[PolyTerm](terms.len)
  for i in 0 ..< terms.len:
    s[i] = terms[i]
    var td = 0
    for v in 0 ..< MAX_VARS:
      td += terms[i].exps[v]
    if td > d: d = td
  Poly(terms: s, deg: d)

proc evalPolyAndGrad*(p: Poly, z: openArray[Complex64], nVars: int, grad: var openArray[Complex64]): Complex64 =
  for v in 0 ..< nVars:
    grad[v] = c64(0.0, 0.0)
  var val = c64(0.0, 0.0)
  for idx in 0 ..< p.terms.len:
    let t = p.terms[idx]
    var prod = t.coeff
    for v in 0 ..< nVars:
      if t.exps[v] > 0:
        prod = prod * powInt(z[v], t.exps[v])
    val = val + prod

    for v in 0 ..< nVars:
      let ev = t.exps[v]
      if ev > 0:
        var dprod = float64(ev) * t.coeff
        if ev - 1 > 0:
          dprod = dprod * powInt(z[v], ev - 1)
        for u in 0 ..< nVars:
          if u != v and t.exps[u] > 0:
            dprod = dprod * powInt(z[u], t.exps[u])
        grad[v] = grad[v] + dprod
  val

proc evalSystem*(sys: PolySystem, z: openArray[Complex64], fOut: var seq[Complex64]) =
  let n = sys.nVars
  fOut.setLen(n)
  var gradTmp: array[MAX_VARS, Complex64]
  for i in 0 ..< n:
    fOut[i] = evalPolyAndGrad(sys.eqs[i], z, n, gradTmp)

proc evalSystemAndJac*(sys: PolySystem, z: openArray[Complex64], fOut: var seq[Complex64], jOut: var seq[Complex64]) =
  let n = sys.nVars
  fOut.setLen(n)
  jOut.setLen(n * n)
  var gradTmp: array[MAX_VARS, Complex64]
  for i in 0 ..< n:
    fOut[i] = evalPolyAndGrad(sys.eqs[i], z, n, gradTmp)
    for j in 0 ..< n:
      jOut[i * n + j] = gradTmp[j]

proc buildTotalDegreeStart*(target: PolySystem, seedOffsets: openArray[Complex64]): (PolySystem, seq[seq[Complex64]]) =
  ## Builds total-degree start system G_i(z) = z_i^{d_i} - b_i^{d_i}
  ## and enumerates all prod(d_i) exact start roots.
  let n = target.nVars
  var gEqs = newSeq[Poly](n)
  var degs = newSeq[int](n)
  var totalRoots = 1
  for i in 0 ..< n:
    let d = max(1, target.eqs[i].deg)
    degs[i] = d
    totalRoots *= d
    let biPow = powInt(seedOffsets[i], d)
    var e = [0, 0, 0, 0]
    e[i] = d
    gEqs[i] = makePoly([
      PolyTerm(coeff: c64(1.0, 0.0), exps: e),
      term(-biPow)
    ])

  let startSys = PolySystem(nVars: n, eqs: gEqs)
  var roots = newSeq[seq[Complex64]](totalRoots)
  for rIdx in 0 ..< totalRoots:
    var z = newSeq[Complex64](n)
    var rem = rIdx
    for i in 0 ..< n:
      let d = degs[i]
      let k = rem mod d
      rem = rem div d
      let biPow = powInt(seedOffsets[i], d)
      z[i] = cRoot(biPow, d, k)
    roots[rIdx] = z
  (startSys, roots)
