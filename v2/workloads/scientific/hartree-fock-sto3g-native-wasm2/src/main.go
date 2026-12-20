package main

import (
	"encoding/binary"
	"math"
)

// Static package-level workspace ensures zero heap allocation under TinyGo -gc=leaking.
var gWS SCFWorkspace

const (
	fnvOffset64 uint64 = 14695981039346656037
	fnvPrime64  uint64 = 1099511628211
)

func mixUint64(h, v uint64) uint64 {
	var buf [8]byte
	binary.LittleEndian.PutUint64(buf[:], v)
	for i := 0; i < 8; i++ {
		h ^= uint64(buf[i])
		h *= fnvPrime64
	}
	return h
}

func mixFloat64(h uint64, x float64) uint64 {
	if x == 0.0 {
		x = 0.0
	}
	var q int64
	if x >= 0 {
		q = int64(x*1e8 + 0.5)
	} else {
		q = int64(x*1e8 - 0.5)
	}
	h = mixUint64(h, uint64(q))
	return mixUint64(h, math.Float64bits(x))
}

//export benchmark
func benchmark() uint64 {
	h := fnvOffset64
	fillMolecules(&gWS.mols)

	var convMask uint64
	for i := 0; i < len(gWS.mols); i++ {
		runRHF(&gWS.mols[i], &gWS, &gWS.res)
		res := &gWS.res
		if res.Converged {
			convMask |= (1 << uint(i))
		}
		h = mixUint64(h, uint64(res.NBasis))
		h = mixUint64(h, uint64(res.Iters))
		h = mixFloat64(h, res.ENuc)
		h = mixFloat64(h, res.EElec)
		h = mixFloat64(h, res.ETotal)
		h = mixFloat64(h, res.EMP2)
		h = mixFloat64(h, res.HOMOLUMOGap)
		h = mixFloat64(h, res.DipoleDebye)
		for k := 0; k < res.NBasis; k++ {
			h = mixFloat64(h, res.OrbEnergies[k])
		}
		for a := 0; a < gWS.mols[i].NAtoms; a++ {
			h = mixFloat64(h, res.MullikenChg[a])
		}
	}

	h = mixUint64(h, convMask)
	return h
}

func main() {}
