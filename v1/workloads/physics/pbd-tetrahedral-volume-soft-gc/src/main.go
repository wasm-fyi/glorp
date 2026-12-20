package main

var gMesh TetMesh

//go:wasmexport benchmark
func benchmark() uint64 {
	h := uint64(0x5042445445545632) // "PBDTETV2"

	h = runSceneSquashDrop(&gMesh, h)
	if (h & 0xFFFF0000) == 0xDEAD0000 {
		return h
	}

	h = runScenePlateCompression(&gMesh, h)
	if (h & 0xFFFF0000) == 0xDEAD0000 {
		return h
	}

	h = runSceneTwistStretch(&gMesh, h)
	return h
}

func main() {}
