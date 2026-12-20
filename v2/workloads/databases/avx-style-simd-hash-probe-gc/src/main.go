package main

//go:wasmexport benchmark
func benchmark() uint64 {
	if err := verifyJoinKat(); err != 0 {
		return err
	}
	return runHashJoinWorkload()
}

func main() {}
