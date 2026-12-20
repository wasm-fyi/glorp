package main

const (
	fccFtyp uint32 = 0x66747970
	fccStyp uint32 = 0x73747970
	fccFree uint32 = 0x66726565
	fccUuid uint32 = 0x75756964
	fccMoov uint32 = 0x6d6f6f76
	fccMvhd uint32 = 0x6d766864
	fccTrak uint32 = 0x7472616b
	fccTkhd uint32 = 0x746b6864
	fccMdia uint32 = 0x6d646961
	fccMdhd uint32 = 0x6d646864
	fccHdlr uint32 = 0x68646c72
	fccMinf uint32 = 0x6d696e66
	fccStbl uint32 = 0x7374626c
	fccStsd uint32 = 0x73747364
	fccAvc1 uint32 = 0x61766331
	fccAvcC uint32 = 0x61766343
	fccMp4a uint32 = 0x6d703461
	fccMvex uint32 = 0x6d766578
	fccTrex uint32 = 0x74726578
	fccMoof uint32 = 0x6d6f6f66
	fccMfhd uint32 = 0x6d666864
	fccTraf uint32 = 0x74726166
	fccTfhd uint32 = 0x74666864
	fccTfdt uint32 = 0x74666474
	fccTrun uint32 = 0x7472756e
	fccMdat uint32 = 0x6d646174
)

const (
	maxBoxDepth   = 8
	maxTracks     = 4
	maxSamples    = 256
	maxHeaderBuf  = 16
	maxLeafBuf    = 2048
	maxCodecExtra = 64
)

type BoxCursor struct {
	Type        uint32
	StartOffset uint64
	EndOffset   uint64
	HeaderSize  uint64
	IsContainer bool
}

type TrackInit struct {
	TrackID            uint32
	HandlerType        uint32
	Timescale          uint32
	Width              uint16
	Height             uint16
	Channels           uint16
	SampleRate         uint32
	DefaultSampleIndex uint32
	DefaultDuration    uint32
	DefaultSize        uint32
	DefaultFlags       uint32
	CodecExtraLen      uint16
	CodecExtra         [maxCodecExtra]byte
}

type SampleEntry struct {
	TrackID    uint32
	SeqNum     uint32
	FileOffset uint64
	Size       uint32
	DTS        uint64
	PTS        int64
	Duration   uint32
	Flags      uint32
	IsKeyframe bool
	PayloadCRC uint32
	BytesRead  uint32
}

func isContainerBox(t uint32) bool {
	switch t {
	case fccMoov, fccTrak, fccMdia, fccMinf, fccStbl, fccMvex, fccMoof, fccTraf:
		return true
	default:
		return false
	}
}
