package main

const (
	MaxNodes    = 1024
	MaxContacts = 16384
	InfTime     = int32(0x3FFFFFFF)
	MaxPairs    = 32768
)

type ContactEdge struct {
	U  uint16
	V  uint16
	T  int32
	Dt int32
}

type FrontierPair struct {
	Dep  int32
	Arr  int32
	Next int32
}

type TemporalStats struct {
	ReachCount    uint32
	ArrSum        int64
	LatestDepSum  int64
	MinDurSum     int64
	ShortestHops  uint32
	TableCRC32    uint32
	AvgLatencyQ16 uint32
	AvgMinDurQ16  uint32
}
