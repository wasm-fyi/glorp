package main

//export benchmark
func benchmark() uint64 {
	return runRegoVM()
}

func main() {}
