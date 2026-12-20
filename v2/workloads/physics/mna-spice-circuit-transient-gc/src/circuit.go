package main

const (
	maxNodes     = 32
	maxMNA       = 40
	maxResistors = 48
	maxCaps      = 24
	maxInds      = 12
	maxVSources  = 12
	maxISources  = 12
	maxDiodes    = 16
	maxMosfets   = 16
	maxStamps    = 256
)

const (
	waveDC    = 0
	waveSine  = 1
	wavePulse = 2
	wave2Tone = 3
)

type Resistor struct {
	n1, n2 int
	g      float64
}

type Capacitor struct {
	n1, n2       int
	c            float64
	ic           float64
	prevV, prevI float64
}

type Inductor struct {
	n1, n2       int
	l            float64
	branchIdx    int // MNA row/col index (0-based in full MNA matrix)
	prevV, prevI float64
}

type VSource struct {
	nPos, nNeg int
	branchIdx  int
	waveKind   int
	dc, amp    float64
	freq       float64
	amp2       float64
	freq2      float64
	delay      float64
	width      float64
	period     float64
	rise       float64
}

type ISource struct {
	nPos, nNeg int
	dc, amp    float64
	freq       float64
}

type Diode struct {
	nA, nC int
	is     float64
	nVt    float64
	gmin   float64
	oldVd  float64
}

type Mosfet struct {
	nD, nG, nS int
	isPMOS     bool
	vth        float64
	kp         float64
	lambda     float64
	oldVgs     float64
	oldVds     float64
}

type SparseStamp struct {
	row int
	col int
	val float64
}

type Circuit struct {
	numNodes     int
	numBranches  int
	mnaSize      int
	gmin         float64

	resistors [maxResistors]Resistor
	numRes    int

	caps    [maxCaps]Capacitor
	numCaps int

	inds    [maxInds]Inductor
	numInds int

	vsources [maxVSources]VSource
	numVSrc  int

	isources [maxISources]ISource
	numISrc  int

	diodes    [maxDiodes]Diode
	numDiodes int

	mosfets    [maxMosfets]Mosfet
	numMosfets int

	// Precomputed sparse linear conductance stamps
	linStamps [maxStamps]SparseStamp
	numLin    int
}

func (c *Circuit) reset(numNodes int) {
	c.numNodes = numNodes
	c.numBranches = 0
	c.mnaSize = numNodes
	c.gmin = 1e-11
	c.numRes = 0
	c.numCaps = 0
	c.numInds = 0
	c.numVSrc = 0
	c.numISrc = 0
	c.numDiodes = 0
	c.numMosfets = 0
	c.numLin = 0
}

func (c *Circuit) addResistor(n1, n2 int, r float64) {
	if c.numRes >= maxResistors {
		return
	}
	c.resistors[c.numRes] = Resistor{n1: n1, n2: n2, g: 1.0 / r}
	c.numRes++
}

func (c *Circuit) addCapacitor(n1, n2 int, capVal, ic float64) {
	if c.numCaps >= maxCaps {
		return
	}
	c.caps[c.numCaps] = Capacitor{n1: n1, n2: n2, c: capVal, ic: ic}
	c.numCaps++
}

func (c *Circuit) addInductor(n1, n2 int, lVal float64) {
	if c.numInds >= maxInds || c.mnaSize >= maxMNA {
		return
	}
	br := c.numNodes + c.numBranches
	c.numBranches++
	c.mnaSize++
	c.inds[c.numInds] = Inductor{n1: n1, n2: n2, l: lVal, branchIdx: br}
	c.numInds++
}

func (c *Circuit) addVSource(nPos, nNeg, waveKind int, dc, amp, freq float64) int {
	if c.numVSrc >= maxVSources || c.mnaSize >= maxMNA {
		return -1
	}
	br := c.numNodes + c.numBranches
	c.numBranches++
	c.mnaSize++
	idx := c.numVSrc
	c.vsources[idx] = VSource{
		nPos: nPos, nNeg: nNeg, branchIdx: br,
		waveKind: waveKind, dc: dc, amp: amp, freq: freq,
	}
	c.numVSrc++
	return idx
}

func (c *Circuit) addDiode(nA, nC int, isVal, nVt float64) {
	if c.numDiodes >= maxDiodes {
		return
	}
	c.diodes[c.numDiodes] = Diode{nA: nA, nC: nC, is: isVal, nVt: nVt, gmin: 1e-11}
	c.numDiodes++
}

func (c *Circuit) addMosfet(nD, nG, nS int, isPMOS bool, vth, kp, lambda float64) {
	if c.numMosfets >= maxMosfets {
		return
	}
	c.mosfets[c.numMosfets] = Mosfet{
		nD: nD, nG: nG, nS: nS, isPMOS: isPMOS,
		vth: vth, kp: kp, lambda: lambda,
	}
	c.numMosfets++
}

func (c *Circuit) pushLinStamp(r, col int, val float64) {
	if r < 0 || col < 0 || c.numLin >= maxStamps {
		return
	}
	// Merge if same (row, col) already present
	for i := 0; i < c.numLin; i++ {
		if c.linStamps[i].row == r && c.linStamps[i].col == col {
			c.linStamps[i].val += val
			return
		}
	}
	c.linStamps[c.numLin] = SparseStamp{row: r, col: col, val: val}
	c.numLin++
}

// compileLinearStamps builds static sparse stamp list for resistors, Gmin, and VSource KVL/KCL incidence.
func (c *Circuit) compileLinearStamps() {
	c.numLin = 0
	for i := 0; i < c.numNodes; i++ {
		c.pushLinStamp(i, i, c.gmin)
	}
	for i := 0; i < c.numRes; i++ {
		r := c.resistors[i]
		if r.n1 > 0 {
			c.pushLinStamp(r.n1-1, r.n1-1, r.g)
			if r.n2 > 0 {
				c.pushLinStamp(r.n1-1, r.n2-1, -r.g)
			}
		}
		if r.n2 > 0 {
			c.pushLinStamp(r.n2-1, r.n2-1, r.g)
			if r.n1 > 0 {
				c.pushLinStamp(r.n2-1, r.n1-1, -r.g)
			}
		}
	}
	for i := 0; i < c.numVSrc; i++ {
		vs := c.vsources[i]
		if vs.nPos > 0 {
			c.pushLinStamp(vs.nPos-1, vs.branchIdx, 1.0)
			c.pushLinStamp(vs.branchIdx, vs.nPos-1, 1.0)
		}
		if vs.nNeg > 0 {
			c.pushLinStamp(vs.nNeg-1, vs.branchIdx, -1.0)
			c.pushLinStamp(vs.branchIdx, vs.nNeg-1, -1.0)
		}
	}
	for i := 0; i < c.numInds; i++ {
		ind := c.inds[i]
		if ind.n1 > 0 {
			c.pushLinStamp(ind.n1-1, ind.branchIdx, 1.0)
			c.pushLinStamp(ind.branchIdx, ind.n1-1, 1.0)
		}
		if ind.n2 > 0 {
			c.pushLinStamp(ind.n2-1, ind.branchIdx, -1.0)
			c.pushLinStamp(ind.branchIdx, ind.n2-1, -1.0)
		}
	}
}
