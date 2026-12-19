package main

//export benchmark
func benchmark() uint64 {
	return runMoveWorkload()
}

func main() {}
