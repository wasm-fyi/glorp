package main

var (
	cachedStream   []byte
	cachedExpected []ExpectedSample
	demuxerInst    FragmentDemuxer
)

func fnv1a64u64(h, v uint64) uint64 {
	for s := uint(0); s < 64; s += 8 {
		h ^= (v >> s) & 0xFF
		h *= 1099511628211
	}
	return h
}

func fnv1a64u32(h uint64, v uint32) uint64 {
	for s := uint(0); s < 32; s += 8 {
		h ^= uint64((v >> s) & 0xFF)
		h *= 1099511628211
	}
	return h
}

//go:wasmexport benchmark
func benchmark() uint64 {
	if cachedStream == nil {
		cachedStream, cachedExpected = buildTestFmp4Stream()
	}

	demuxerInst.Reset()

	// Feed fragmented MP4 in unaligned irregular chunks to stress header/largesize/trun/mdat boundaries
	chunkSizes := [7]int{7, 13, 31, 5, 64, 19, 127}
	pos := 0
	step := 0
	for pos < len(cachedStream) {
		sz := chunkSizes[step%len(chunkSizes)]
		end := pos + sz
		if end > len(cachedStream) {
			end = len(cachedStream)
		}
		if !demuxerInst.Feed(cachedStream[pos:end]) {
			return 0xDEAD000100000000 | uint64(demuxerInst.ErrorCode)
		}
		pos = end
		step++
	}

	if demuxerInst.depth != 0 || demuxerInst.NumTracks != 2 || demuxerInst.FragmentCount != 4 {
		return 0xDEAD000200000000 | uint64(demuxerInst.NumTracks<<8) | uint64(demuxerInst.FragmentCount)
	}
	if demuxerInst.Tracks[0].Width != 1280 || demuxerInst.Tracks[0].Height != 720 || demuxerInst.Tracks[0].CodecExtraLen != 17 {
		return 0xDEAD000300000000
	}
	if demuxerInst.Tracks[1].SampleRate != 48000 || demuxerInst.Tracks[1].Channels != 2 {
		return 0xDEAD000400000000
	}
	if demuxerInst.NumSamples != len(cachedExpected) {
		return 0xDEAD000500000000 | uint64(demuxerInst.NumSamples)
	}

	checksum := uint64(14695981039346656037)
	checksum = fnv1a64u32(checksum, demuxerInst.MajorBrand)
	checksum = fnv1a64u32(checksum, demuxerInst.MovieTimescale)

	for t := 0; t < demuxerInst.NumTracks; t++ {
		tr := &demuxerInst.Tracks[t]
		checksum = fnv1a64u32(checksum, tr.TrackID)
		checksum = fnv1a64u32(checksum, tr.HandlerType)
		checksum = fnv1a64u32(checksum, tr.Timescale)
		checksum = fnv1a64u32(checksum, (uint32(tr.Width)<<16)|uint32(tr.Height))
		for k := 0; k < int(tr.CodecExtraLen); k++ {
			checksum = fnv1a64u32(checksum, uint32(tr.CodecExtra[k]))
		}
	}

	for i := 0; i < demuxerInst.NumSamples; i++ {
		s := &demuxerInst.Samples[i]
		exp := &cachedExpected[i]
		if s.TrackID != exp.TrackID || s.DTS != exp.DTS || s.PTS != exp.PTS ||
			s.IsKeyframe != exp.IsKeyframe || s.PayloadCRC != exp.CRC32 {
			return 0xDEAD000600000000 | uint64(i)
		}
		checksum = fnv1a64u32(checksum, s.TrackID)
		checksum = fnv1a64u64(checksum, s.FileOffset)
		checksum = fnv1a64u64(checksum, s.DTS)
		checksum = fnv1a64u64(checksum, uint64(s.PTS))
		checksum = fnv1a64u32(checksum, s.PayloadCRC)
	}

	return checksum
}

func main() {}
