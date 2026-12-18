package main

const (
	numTapes        = 3
	transTableCap   = 2048 // power of 2
	moveLeft   int8 = -1
	moveStay   int8 = 0
	moveRight  int8 = 1
)

type RunStatus uint8

const (
	StatusRunning RunStatus = iota
	StatusAccept
	StatusReject
	StatusNoTransition
	StatusStepLimit
)

type Transition struct {
	key       uint32 // (state << 24) | (s0 << 16) | (s1 << 8) | s2
	nextState uint8
	writes    [numTapes]byte
	moves     [numTapes]int8
	occupied  bool
}

type MultiTapeTM struct {
	tapes     [numTapes]SparseTape
	heads     [numTapes]int32
	table     [transTableCap]Transition
	state     uint8
	acceptSt  uint8
	rejectSt  uint8
	steps     uint64
	maxSteps  uint64
	ruleCount uint32
}

func packTransKey(state uint8, s0, s1, s2 byte) uint32 {
	return (uint32(state) << 24) | (uint32(s0) << 16) | (uint32(s1) << 8) | uint32(s2)
}

func hashTransKey(k uint32) int {
	x := k
	x ^= x >> 16
	x *= 0x85ebca6b
	x ^= x >> 13
	x *= 0xc2b2ae35
	x ^= x >> 16
	return int(x & (transTableCap - 1))
}

func (m *MultiTapeTM) ResetRules(acceptState, rejectState uint8) {
	for i := 0; i < transTableCap; i++ {
		m.table[i].occupied = false
	}
	m.acceptSt = acceptState
	m.rejectSt = rejectState
	m.ruleCount = 0
}

func (m *MultiTapeTM) ResetRun(startState uint8, maxSteps uint64) {
	for i := 0; i < numTapes; i++ {
		m.tapes[i].Reset()
		m.heads[i] = 0
	}
	m.state = startState
	m.steps = 0
	m.maxSteps = maxSteps
}

func (m *MultiTapeTM) AddRule(state uint8, s0, s1, s2 byte, nextState uint8, w0, w1, w2 byte, m0, m1, m2 int8) {
	key := packTransKey(state, s0, s1, s2)
	idx := hashTransKey(key)
	for probe := 0; probe < transTableCap; probe++ {
		slot := &m.table[idx]
		if !slot.occupied || slot.key == key {
			if !slot.occupied {
				m.ruleCount++
			}
			slot.key = key
			slot.nextState = nextState
			slot.writes = [numTapes]byte{w0, w1, w2}
			slot.moves = [numTapes]int8{m0, m1, m2}
			slot.occupied = true
			return
		}
		idx = (idx + 1) & (transTableCap - 1)
	}
}

func (m *MultiTapeTM) lookupRule(state uint8, s0, s1, s2 byte) *Transition {
	key := packTransKey(state, s0, s1, s2)
	idx := hashTransKey(key)
	for probe := 0; probe < transTableCap; probe++ {
		slot := &m.table[idx]
		if !slot.occupied {
			return nil
		}
		if slot.key == key {
			return slot
		}
		idx = (idx + 1) & (transTableCap - 1)
	}
	return nil
}

func (m *MultiTapeTM) Run() RunStatus {
	for {
		if m.state == m.acceptSt {
			return StatusAccept
		}
		if m.state == m.rejectSt {
			return StatusReject
		}
		if m.steps >= m.maxSteps {
			return StatusStepLimit
		}

		s0 := m.tapes[0].Read(m.heads[0])
		s1 := m.tapes[1].Read(m.heads[1])
		s2 := m.tapes[2].Read(m.heads[2])

		tr := m.lookupRule(m.state, s0, s1, s2)
		if tr == nil {
			return StatusNoTransition
		}

		m.tapes[0].Write(m.heads[0], tr.writes[0])
		m.tapes[1].Write(m.heads[1], tr.writes[1])
		m.tapes[2].Write(m.heads[2], tr.writes[2])

		m.heads[0] += int32(tr.moves[0])
		m.heads[1] += int32(tr.moves[1])
		m.heads[2] += int32(tr.moves[2])

		m.state = tr.nextState
		m.steps++
	}
}
