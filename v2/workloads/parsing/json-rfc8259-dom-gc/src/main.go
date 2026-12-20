package main

var gArena DomArena

//go:wasmexport benchmark
func benchmark() uint64 {
	synth := buildSynthPayload()
	h := uint64(14695981039346656037)

	for iter := 0; iter < 6; iter++ {
		for i := 0; i < numValidDocs; i++ {
			root, err := ParseJSON(&gArena, getValidDoc(i))
			h = fnvU64(h, uint64(err))
			h = fnvU64(h, uint64(gArena.NodeCount))
			if err == ErrOK {
				h = gArena.HashSubtree(root, h)
				if i == 1 {
					q1 := gArena.QueryPointer(root, "/a~1b")
					q2 := gArena.QueryPointer(root, "/c~0d/2")
					q3 := gArena.QueryPointer(root, "/surrogates")
					h = gArena.HashSubtree(q1, h)
					h = gArena.HashSubtree(q2, h)
					h = gArena.HashSubtree(q3, h)
				}
			}
		}

		root, err := ParseJSON(&gArena, synth)
		h = fnvU64(h, uint64(err))
		h = fnvU64(h, uint64(gArena.NodeCount))
		if err == ErrOK {
			h = gArena.HashSubtree(root, h)
			qEmoji := gArena.QueryPointer(root, "/meta/emoji")
			qRec := gArena.QueryPointer(root, "/records/42/score")
			qFlag := gArena.QueryPointer(root, "/records/99/flags/1")
			h = gArena.HashSubtree(qEmoji, h)
			h = gArena.HashSubtree(qRec, h)
			h = gArena.HashSubtree(qFlag, h)
		}

		for i := 0; i < numInvalidDocs; i++ {
			_, err := ParseJSON(&gArena, getInvalidDoc(i))
			if err == ErrOK {
				return 0xDEAD0001
			}
			h = fnvU64(h, uint64(err))
		}
	}

	return h
}

func main() {}
