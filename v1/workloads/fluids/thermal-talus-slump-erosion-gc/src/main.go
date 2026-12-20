package main

import "math"

var gTerrain TerrainField

func fnv1a64U64(h, v uint64) uint64 {
	for s := uint(0); s < 64; s += 8 {
		h ^= (v >> s) & 0xff
		h *= 1099511628211
	}
	return h
}

func hashTerrain(h uint64, tf *TerrainField, maxSlope float64) uint64 {
	qSlope := uint64(int64(math.Round(maxSlope * 1e5)))
	h = fnv1a64U64(h, qSlope)

	for i := 0; i < GridCells; i++ {
		qh := uint64(int64(math.Round(tf.Height[i] * 1e5)))
		h = fnv1a64U64(h, qh)
		qscree := uint64(int64(math.Round((tf.Height[i] - tf.InitH[i]) * 1e5)))
		h = fnv1a64U64(h, qscree)
	}
	return h
}

//go:wasmexport benchmark
func benchmark() uint64 {
	checksum := uint64(14695981039346656037)
	reposeTan := 0.65 // ~33 degree scree angle of repose

	// 1. Mesa cliff thermal talus slumping
	gTerrain.InitMesaCliff()
	mass0 := gTerrain.TotalMass()
	initSlope := gTerrain.ThermalSlumpStep(reposeTan, 0.45)
	finalSlope := initSlope
	for step := 1; step < 55; step++ {
		finalSlope = gTerrain.ThermalSlumpStep(reposeTan, 0.45)
	}
	mass1 := gTerrain.TotalMass()
	if math.Abs(mass1-mass0) > 1e-6 || finalSlope >= initSlope {
		return 0xDEAD6001
	}
	checksum = hashTerrain(checksum, &gTerrain, finalSlope)

	// 2. Fault scarp ridge weathering
	gTerrain.InitFaultRidge()
	fMass0 := gTerrain.TotalMass()
	fInitSlope := gTerrain.ThermalSlumpStep(reposeTan, 0.45)
	fFinalSlope := fInitSlope
	for step := 1; step < 55; step++ {
		fFinalSlope = gTerrain.ThermalSlumpStep(reposeTan, 0.45)
	}
	fMass1 := gTerrain.TotalMass()
	if math.Abs(fMass1-fMass0) > 1e-6 || fFinalSlope >= fInitSlope {
		return 0xDEAD6002
	}
	checksum = hashTerrain(checksum, &gTerrain, fFinalSlope)

	return checksum
}

func main() {}
