package main

var gWS Workspace

//go:wasmexport benchmark
func benchmark() uint64 {
	h := uint64(14695981039346656037)
	if !verifyKATJordan(&gWS, &h) {
		return 0xDEAD2001
	}
	if !verifyKATBlockEquivalence(&gWS, &h) {
		return 0xDEAD2002
	}
	if !runHeavySuite(&gWS, &h) {
		return 0xDEAD2003
	}
	return h
}

func main() {}
