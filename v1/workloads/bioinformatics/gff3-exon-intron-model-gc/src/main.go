package main

var (
	gModel      GFF3Model
	gCorpusInit bool
	gCorpus     []byte
)

//go:wasmexport benchmark
func benchmark() uint64 {
	if !gCorpusInit {
		gCorpus = buildGFF3Corpus()
		gCorpusInit = true
	}
	gModel.Reset()
	gModel.Parse(gCorpus)
	_, h := gModel.AnalyzeTranscripts()
	return h
}

func main() {}
