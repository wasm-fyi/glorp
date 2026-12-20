package main

var (
	gCircuit Circuit
	gSolver  MNASolver
)

//go:wasmexport benchmark
func benchmark() uint64 {
	h := uint64(0x4D4E415350494332) // "MNASPIC2"

	h = runBridgeRectifier(&gCircuit, &gSolver, h)
	if (h & 0xFFFF0000) == 0xDEAD0000 {
		return h
	}

	h = runMosfetAudioAmp(&gCircuit, &gSolver, h)
	if (h & 0xFFFF0000) == 0xDEAD0000 {
		return h
	}

	h = runCmosRingOscillator(&gCircuit, &gSolver, h)
	return h
}

func main() {}
