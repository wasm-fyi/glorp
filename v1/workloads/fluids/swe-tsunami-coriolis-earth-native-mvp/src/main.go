package main

//go:export benchmark
func benchmark() uint64 {
	gTsunami.Reset()
	for step := 0; step < NumSteps; step++ {
		gTsunami.stepPropagator(step, TimeStep)
	}
	return gTsunami.ComputeWaveChecksum()
}

func main() {}
