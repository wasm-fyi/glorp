package main

var (
	gCorpusBuf [96 * 1024]byte
	gCorpusLen int
)

func putStr(s string) {
	n := copy(gCorpusBuf[gCorpusLen:], s)
	gCorpusLen += n
}

func putByte(c byte) {
	if gCorpusLen < len(gCorpusBuf) {
		gCorpusBuf[gCorpusLen] = c
		gCorpusLen++
	}
}

func putInt(v int) {
	if v == 0 {
		putByte('0')
		return
	}
	if v < 0 {
		putByte('-')
		v = -v
	}
	var digits [20]byte
	n := 0
	for v > 0 {
		digits[n] = byte('0' + v%10)
		v /= 10
		n++
	}
	for i := n - 1; i >= 0; i-- {
		putByte(digits[i])
	}
}

func buildGFF3Corpus() []byte {
	gCorpusLen = 0
	putStr("##gff-version 3\n")
	putStr("##sequence-region chr1 1 500000\n")
	putStr("##sequence-region chr2 1 420000\n")
	putStr("##sequence-region chr3 1 360000\n")

	chroms := [3]string{"chr1", "chr2", "chr3"}
	state := uint64(0x9e3779b97f4a7c15)

	featCounter := 0
	for g := 0; g < 64; g++ {
		chr := chroms[g%3]
		strand := "+"
		if g%2 == 1 {
			strand = "-"
		}
		gStart := 1000 + (g/3)*12000
		state += 0x9e3779b97f4a7c15
		z := state
		z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9
		z = (z ^ (z >> 27)) * 0x94d049bb133111eb
		r0 := z ^ (z >> 31)
		nExons := 3 + int(r0%5)

		var exStart [8]int
		var exEnd [8]int
		cur := gStart
		for e := 0; e < nExons; e++ {
			state += 0x9e3779b97f4a7c15
			z = state
			z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9
			z = (z ^ (z >> 27)) * 0x94d049bb133111eb
			r1 := z ^ (z >> 31)
			elen := 120 + int(r1%260)
			if e == 0 || e == nExons-1 {
				elen += 90
			}
			exStart[e] = cur
			exEnd[e] = cur + elen - 1

			state += 0x9e3779b97f4a7c15
			z = state
			z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9
			z = (z ^ (z >> 27)) * 0x94d049bb133111eb
			r2 := z ^ (z >> 31)
			intron := 180 + int(r2%650)
			cur = exEnd[e] + 1 + intron
		}
		gEnd := exEnd[nExons-1]

		putStr(chr)
		putStr("\tglorp_annot\tgene\t")
		putInt(gStart)
		putByte('\t')
		putInt(gEnd)
		putStr("\t.\t")
		putStr(strand)
		putStr("\t.\tID=gene")
		putInt(g + 1)
		putStr(";Name=G%3B")
		putInt(g + 1)
		putByte('\n')

		nIso := 1
		if g%3 == 0 {
			nIso = 2
		}

		for iso := 0; iso < nIso; iso++ {
			mStart := exStart[0]
			mEnd := exEnd[nExons-1]
			putStr(chr)
			putStr("\tglorp_annot\tmRNA\t")
			putInt(mStart)
			putByte('\t')
			putInt(mEnd)
			putStr("\t.\t")
			putStr(strand)
			putStr("\t.\tID=gene")
			putInt(g + 1)
			putStr(".t")
			putInt(iso + 1)
			putStr(";Parent=gene")
			putInt(g + 1)
			putByte('\n')

			if iso == 0 {
				for e := 0; e < nExons; e++ {
					featCounter++
					putStr(chr)
					putStr("\tglorp_annot\texon\t")
					putInt(exStart[e])
					putByte('\t')
					putInt(exEnd[e])
					putStr("\t.\t")
					putStr(strand)
					putStr("\t.\tID=exon_")
					putInt(featCounter)
					putStr(";Parent=gene")
					putInt(g + 1)
					putStr(".t1")
					if nIso == 2 && !(nExons >= 4 && e == 1) {
						putStr(",gene")
						putInt(g + 1)
						putStr(".t2")
					}
					putByte('\n')
				}
			}

			var cdsS [8]int
			var cdsE [8]int
			nCds := 0
			for e := 0; e < nExons; e++ {
				if iso == 1 && nExons >= 4 && e == 1 {
					continue
				}
				cs := exStart[e]
				ce := exEnd[e]
				if e == 0 {
					cs += 45
				}
				if e == nExons-1 {
					ce -= 60
				}
				if ce >= cs {
					cdsS[nCds] = cs
					cdsE[nCds] = ce
					nCds++
				}
			}

			tot := 0
			for k := 0; k < nCds; k++ {
				tot += cdsE[k] - cdsS[k] + 1
			}
			rem := tot % 3
			if rem != 0 && nCds > 0 {
				if strand == "+" {
					cdsE[nCds-1] -= rem
				} else {
					cdsS[0] += rem
				}
			}

			phase := 0
			if strand == "+" {
				for k := 0; k < nCds; k++ {
					usePhase := phase
					if g == 17 && iso == 0 && k == 1 {
						usePhase = (phase + 1) % 3
					}
					featCounter++
					putStr(chr)
					putStr("\tglorp_annot\tCDS\t")
					putInt(cdsS[k])
					putByte('\t')
					putInt(cdsE[k])
					putStr("\t.\t+\t")
					putInt(usePhase)
					putStr("\tID=cds_")
					putInt(featCounter)
					putStr(";Parent=gene")
					putInt(g + 1)
					putStr(".t")
					putInt(iso + 1)
					putByte('\n')
					segLen := cdsE[k] - cdsS[k] + 1
					phase = (3 - ((segLen - usePhase) % 3)) % 3
				}
			} else {
				for k := nCds - 1; k >= 0; k-- {
					usePhase := phase
					if g == 17 && iso == 0 && k == 0 {
						usePhase = (phase + 2) % 3
					}
					featCounter++
					putStr(chr)
					putStr("\tglorp_annot\tCDS\t")
					putInt(cdsS[k])
					putByte('\t')
					putInt(cdsE[k])
					putStr("\t.\t-\t")
					putInt(usePhase)
					putStr("\tID=cds_")
					putInt(featCounter)
					putStr(";Parent=gene")
					putInt(g + 1)
					putStr(".t")
					putInt(iso + 1)
					putByte('\n')
					segLen := cdsE[k] - cdsS[k] + 1
					phase = (3 - ((segLen - usePhase) % 3)) % 3
				}
			}
		}
	}

	putStr("###\n")
	return gCorpusBuf[:gCorpusLen]
}
