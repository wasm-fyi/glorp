package main

const (
	NumSymbols    = 256
	NumBuckets    = 16
	MaxModelTotal = 16384
)

// AdaptiveModel maintains a 256-symbol adaptive frequency table with
// 16-bucket partial sums for O(16) cumulative lookup and periodic rescaling.
type AdaptiveModel struct {
	freq         [NumSymbols]uint16
	bucketSum    [NumBuckets]uint32
	total        uint32
	adaptStep    uint16
	rescaleCount uint32
}

func (m *AdaptiveModel) Reset(adaptStep uint16) {
	for i := 0; i < NumSymbols; i++ {
		m.freq[i] = 1
	}
	for b := 0; b < NumBuckets; b++ {
		m.bucketSum[b] = 16
	}
	m.total = NumSymbols
	if adaptStep == 0 {
		adaptStep = 8
	}
	m.adaptStep = adaptStep
	m.rescaleCount = 0
}

func (m *AdaptiveModel) GetRange(sym byte) (cum uint32, freq uint32, total uint32) {
	b := int(sym >> 4)
	for i := 0; i < b; i++ {
		cum += m.bucketSum[i]
	}
	base := b << 4
	for i := base; i < int(sym); i++ {
		cum += uint32(m.freq[i])
	}
	return cum, uint32(m.freq[sym]), m.total
}

func (m *AdaptiveModel) FindByCount(target uint32) (sym byte, cum uint32, freq uint32) {
	var acc uint32
	var b int
	for b = 0; b < NumBuckets-1; b++ {
		next := acc + m.bucketSum[b]
		if target < next {
			break
		}
		acc = next
	}
	base := b << 4
	for i := base; i < base+16; i++ {
		f := uint32(m.freq[i])
		if target < acc+f || i == NumSymbols-1 {
			return byte(i), acc, f
		}
		acc += f
	}
	return 255, acc, uint32(m.freq[255])
}

func (m *AdaptiveModel) Update(sym byte) {
	m.freq[sym] += m.adaptStep
	m.bucketSum[sym>>4] += uint32(m.adaptStep)
	m.total += uint32(m.adaptStep)

	if m.total >= MaxModelTotal {
		m.Rescale()
	}
}

func (m *AdaptiveModel) Rescale() {
	var newTotal uint32
	for b := 0; b < NumBuckets; b++ {
		var bSum uint32
		base := b << 4
		for i := base; i < base+16; i++ {
			f := (m.freq[i] + 1) >> 1
			if f == 0 {
				f = 1
			}
			m.freq[i] = f
			bSum += uint32(f)
		}
		m.bucketSum[b] = bSum
		newTotal += bSum
	}
	m.total = newTotal
	m.rescaleCount++
}
