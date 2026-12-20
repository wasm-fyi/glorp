package main

//go:export benchmark
func benchmark() uint64 {
	if err := verifyJoinKat(); err != 0 {
		return err
	}
	return runHashJoinWorkload()
}

func main() {}
