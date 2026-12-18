package main

const (
	PageTuples      = 32
	OuterBlockPages = 4
	OuterBlockCap   = PageTuples * OuterBlockPages
	OuterTotalPages = 16
	InnerTotalPages = 16
	OuterRelCap     = OuterTotalPages * PageTuples
	InnerRelCap     = InnerTotalPages * PageTuples
)

type Tuple struct {
	ID   uint32
	Key  int32
	Low  int32
	High int32
	Val  int32
	Dept uint16
	Tag  uint16
}

type Page [PageTuples]Tuple

type Relation struct {
	Pages    []Page
	NumPages int
}

type JoinStats struct {
	MatchCount uint64
	SumVal     int64
	PairHash   uint64
	BlockLoads uint64
	PageLoads  uint64
}
