package main

type SpriteRect struct {
	ID int32
	W  int32
	H  int32
}

type Placement struct {
	ID      int32
	X       int32
	Y       int32
	W       int32
	H       int32
	Rotated bool
}

type SkylineNode struct {
	X     int32
	Y     int32
	Width int32
}

type FreeRect struct {
	X int32
	Y int32
	W int32
	H int32
}

type PackerStats struct {
	AtlasW             int32
	AtlasH             int32
	UsedArea           int64
	SkylinePlacements  int32
	WasteMapPlacements int32
	Rotations          int32
	WasteMerges        int32
	MaxSkylineNodes    int32
}

type SortOrder int

const (
	SortAreaDesc SortOrder = iota
	SortMaxSideDesc
	SortHeightDesc
	SortWidthDesc
	SortPerimeterDesc
)
