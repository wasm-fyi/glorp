# SPICE Modified Nodal Analysis (MNA) circuit representation and companion state.

const
  MAX_NODES* = 24
  MAX_VSRCS* = 8
  MAX_INDS* = 12
  MAX_UNKNOWNS* = 44
  MAX_RES* = 32
  MAX_CAPS* = 20
  MAX_DIODES* = 12
  MAX_BJTS* = 4

type
  WaveformKind* = enum
    wfDC, wfSin, wfPulse

  IntegMethod* = enum
    imBackEuler, imTrapezoidal, imGear2

  Resistor* = object
    n1*, n2*: int32
    r*: float64

  Capacitor* = object
    n1*, n2*: int32
    c*: float64
    vPrev*, vPrev2*: float64
    iPrev*, iPrev2*: float64

  Inductor* = object
    n1*, n2*: int32
    l*: float64
    branchIdx*: int32 # MNA row/col index for inductor current
    iPrev*, iPrev2*: float64
    vPrev*, vPrev2*: float64

  Diode* = object
    anode*, cathode*: int32
    isat*: float64    # saturation current Is (A)
    nEmit*: float64   # emission coefficient
    vt*: float64      # thermal voltage (V)
    cjo*: float64     # zero-bias junction capacitance (F)
    vj*: float64      # junction built-in potential (V)
    tt*: float64      # transit time (s)
    vCrit*: float64   # SPICE critical voltage for pnjlim
    vdPrev*: float64  # voltage from previous Newton / accepted step
    vdStepPrev*: float64
    vdStepPrev2*: float64
    qdPrev*, qdPrev2*: float64
    icPrev*: float64  # capacitive current at previous time step

  BJT* = object
    nc*, nb*, ne*: int32
    isat*: float64
    bf*, br*: float64
    vaf*: float64
    vt*: float64
    vCrit*: float64
    vbePrev*, vbcPrev*: float64

  VSource* = object
    nPos*, nNeg*: int32
    branchIdx*: int32
    kind*: WaveformKind
    v1*, v2*: float64
    freq*, phase*: float64
    delay*, tr*, tf*, pw*, period*: float64

  Circuit* = object
    nNodes*: int32    # highest non-ground node index (1..nNodes)
    nUnknowns*: int32 # nNodes + nVsrcs + nInds
    nRes*, nCaps*, nInds*, nDiodes*, nBjts*, nVsrcs*: int32
    res*: array[MAX_RES, Resistor]
    caps*: array[MAX_CAPS, Capacitor]
    inds*: array[MAX_INDS, Inductor]
    diodes*: array[MAX_DIODES, Diode]
    bjts*: array[MAX_BJTS, BJT]
    vsrcs*: array[MAX_VSRCS, VSource]
    # MNA linear system buffers (static, zero heap allocation)
    matA*: array[MAX_UNKNOWNS, array[MAX_UNKNOWNS, float64]]
    matBackup*: array[MAX_UNKNOWNS, array[MAX_UNKNOWNS, float64]]
    rhs*: array[MAX_UNKNOWNS, float64]
    rhsBackup*: array[MAX_UNKNOWNS, float64]
    sol*: array[MAX_UNKNOWNS, float64]
    solPrev*: array[MAX_UNKNOWNS, float64]
    solPrev2*: array[MAX_UNKNOWNS, float64]
    solPrev3*: array[MAX_UNKNOWNS, float64]
    deltaX*: array[MAX_UNKNOWNS, float64]
    resid*: array[MAX_UNKNOWNS, float64]

  TransientMetrics* = object
    acceptedSteps*: int32
    rejectedSteps*: int32
    newtonIters*: int32
    gear2Switches*: int32
    rmsOut*: float64
    minOut*: float64
    maxOut*: float64
    maxIndCurr*: float64
    waveHash*: uint64

proc resetCircuit*(c: var Circuit, nNodes: int32) =
  c.nNodes = nNodes
  c.nUnknowns = nNodes
  c.nRes = 0
  c.nCaps = 0
  c.nInds = 0
  c.nDiodes = 0
  c.nBjts = 0
  c.nVsrcs = 0
  for i in 0 ..< MAX_UNKNOWNS:
    c.sol[i] = 0.0
    c.solPrev[i] = 0.0
    c.solPrev2[i] = 0.0
    c.solPrev3[i] = 0.0
    c.rhs[i] = 0.0

proc addResistor*(c: var Circuit, n1, n2: int32, r: float64) =
  let idx = c.nRes
  c.res[idx] = Resistor(n1: n1, n2: n2, r: r)
  c.nRes = idx + 1

proc addCapacitor*(c: var Circuit, n1, n2: int32, cap: float64) =
  let idx = c.nCaps
  c.caps[idx] = Capacitor(n1: n1, n2: n2, c: cap)
  c.nCaps = idx + 1

proc addInductor*(c: var Circuit, n1, n2: int32, ind: float64) =
  let idx = c.nInds
  let bIdx = c.nUnknowns
  c.nUnknowns = bIdx + 1
  c.inds[idx] = Inductor(n1: n1, n2: n2, l: ind, branchIdx: bIdx)
  c.nInds = idx + 1

proc addVSourceDC*(c: var Circuit, nPos, nNeg: int32, vdc: float64) =
  let idx = c.nVsrcs
  let bIdx = c.nUnknowns
  c.nUnknowns = bIdx + 1
  c.vsrcs[idx] = VSource(nPos: nPos, nNeg: nNeg, branchIdx: bIdx, kind: wfDC, v1: vdc)
  c.nVsrcs = idx + 1

proc addVSourceSin*(c: var Circuit, nPos, nNeg: int32, vOff, vAmp, freq, phase: float64) =
  let idx = c.nVsrcs
  let bIdx = c.nUnknowns
  c.nUnknowns = bIdx + 1
  c.vsrcs[idx] = VSource(
    nPos: nPos, nNeg: nNeg, branchIdx: bIdx,
    kind: wfSin, v1: vOff, v2: vAmp, freq: freq, phase: phase
  )
  c.nVsrcs = idx + 1

proc addVSourcePulse*(c: var Circuit, nPos, nNeg: int32, v1, v2, delay, tr, tf, pw, period: float64) =
  let idx = c.nVsrcs
  let bIdx = c.nUnknowns
  c.nUnknowns = bIdx + 1
  c.vsrcs[idx] = VSource(
    nPos: nPos, nNeg: nNeg, branchIdx: bIdx,
    kind: wfPulse, v1: v1, v2: v2, delay: delay, tr: tr, tf: tf, pw: pw, period: period
  )
  c.nVsrcs = idx + 1
