package main

const (
	refGenomeLen = 42000
	fastqReadLen = 100
	numReads     = 480
	fastqBufCap  = 120 * 1024
)

var (
	gGenome   [refGenomeLen]byte
	gFastqBuf [fastqBufCap]byte
	gFastqLen int
)

func putFastqStr(s string) {
	n := copy(gFastqBuf[gFastqLen:], s)
	gFastqLen += n
}

func putFastqByte(c byte) {
	if gFastqLen < fastqBufCap {
		gFastqBuf[gFastqLen] = c
		gFastqLen++
	}
}

func putFastqInt(v int) {
	if v == 0 {
		putFastqByte('0')
		return
	}
	var digits [16]byte
	n := 0
	for v > 0 {
		digits[n] = byte('0' + v%10)
		v /= 10
		n++
	}
	for i := n - 1; i >= 0; i-- {
		putFastqByte(digits[i])
	}
}

func buildFastqReads(seed uint64) []byte {
	bases := [4]byte{'A', 'C', 'G', 'T'}
	rng := seed

	nextRng := func() uint64 {
		rng += 0x9e3779b97f4a7c15
		z := rng
		z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9
		z = (z ^ (z >> 27)) * 0x94d049bb133111eb
		return z ^ (z >> 31)
	}

	// Synthesize circular bacterial/phage-like genome with repeat regions
	for i := 0; i < refGenomeLen; i++ {
		if i >= 12000 && i < 14000 {
			// Tandemly duplicated region (shared 31-mers)
			gGenome[i] = gGenome[i-10000]
		} else {
			gGenome[i] = bases[nextRng()&3]
		}
	}

	gFastqLen = 0
	for r := 0; r < numReads; r++ {
		start := int(nextRng() % uint64(refGenomeLen-fastqReadLen))
		revComp := (nextRng() & 1) == 1

		putFastqStr("@read_")
		putFastqInt(r + 1)
		putFastqByte('\n')

		// Sequence line with realistic ~0.6% substitution error and rare 'N' base
		var seq [fastqReadLen]byte
		var qual [fastqReadLen]byte
		for j := 0; j < fastqReadLen; j++ {
			idx := start + j
			if revComp {
				idx = start + fastqReadLen - 1 - j
			}
			b := gGenome[idx]
			if revComp {
				switch b {
				case 'A':
					b = 'T'
				case 'T':
					b = 'A'
				case 'C':
					b = 'G'
				case 'G':
					b = 'C'
				}
			}
			roll := nextRng() % 1000
			q := byte('I') // Phred 40
			if roll < 2 {
				b = 'N'
				q = '#' // Phred 2
			} else if roll < 8 {
				b = bases[nextRng()&3]
				q = '\'' // Phred 6
			} else if j > fastqReadLen-6 && (nextRng()%10) < 3 {
				q = '+' // Phred 10 trailing base
			}
			seq[j] = b
			qual[j] = q
		}

		for j := 0; j < fastqReadLen; j++ {
			putFastqByte(seq[j])
		}
		putFastqStr("\n+\n")
		for j := 0; j < fastqReadLen; j++ {
			putFastqByte(qual[j])
		}
		putFastqByte('\n')
	}

	return gFastqBuf[:gFastqLen]
}

func baseTo2Bit(b byte) (uint64, bool) {
	switch b {
	case 'A', 'a':
		return 0, true
	case 'C', 'c':
		return 1, true
	case 'G', 'g':
		return 2, true
	case 'T', 't':
		return 3, true
	default:
		return 0, false
	}
}

type FastqStats struct {
	ReadsParsed  uint32
	ValidKmers   uint64
	FilteredBase uint32
}

func ingestFastqKmers(fastq []byte, laneEven, laneOdd *HLLSketch) FastqStats {
	const k = 31
	const kMask = (uint64(1) << (2 * k)) - 1
	const revShift = 2 * (k - 1)

	var st FastqStats
	pos := 0
	n := len(fastq)

	nextLine := func() []byte {
		if pos >= n {
			return nil
		}
		start := pos
		for pos < n && fastq[pos] != '\n' {
			pos++
		}
		line := fastq[start:pos]
		if pos < n && fastq[pos] == '\n' {
			pos++
		}
		return line
	}

	for pos < n {
		hdr := nextLine()
		seq := nextLine()
		plus := nextLine()
		qual := nextLine()
		if len(hdr) == 0 || len(seq) == 0 || len(plus) == 0 || len(qual) != len(seq) {
			break
		}
		if hdr[0] != '@' || plus[0] != '+' {
			break
		}

		target := laneEven
		if (st.ReadsParsed & 1) == 1 {
			target = laneOdd
		}
		st.ReadsParsed++

		var fwd uint64
		var rev uint64
		validRun := 0

		for i := 0; i < len(seq); i++ {
			// Filter N bases and low-quality bases (Phred < 5, ASCII < '&')
			if qual[i] < '&' {
				validRun = 0
				st.FilteredBase++
				continue
			}
			code, ok := baseTo2Bit(seq[i])
			if !ok {
				validRun = 0
				st.FilteredBase++
				continue
			}

			fwd = ((fwd << 2) | code) & kMask
			rev = (rev >> 2) | ((code ^ 3) << revShift)
			validRun++

			if validRun >= k {
				canon := fwd
				if rev < canon {
					canon = rev
				}
				target.AddHash(mix64(canon))
				st.ValidKmers++
			}
		}
	}

	return st
}
