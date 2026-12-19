package main

import (
	"encoding/binary"
	"hash/crc32"
)

type parserState uint8

const (
	stReadHeader8 parserState = iota
	stReadLargeSize8
	stReadPayload
	stStreamMdat
)

type FragmentDemuxer struct {
	streamPos uint64
	state     parserState

	hdrBuf [maxHeaderBuf]byte
	hdrLen int

	curBox    BoxCursor
	stack     [maxBoxDepth]BoxCursor
	depth     int

	leafBuf [maxLeafBuf]byte
	leafLen int
	leafRem uint64

	// Init segment state
	MajorBrand     uint32
	MovieTimescale uint32
	Tracks         [maxTracks]TrackInit
	NumTracks      int
	curTrackIdx    int

	// Fragment (moof/traf) context
	curMoofOffset  uint64
	curFragSeq     uint32
	FragmentCount  uint32
	curTrafTrackID uint32
	curBaseOffset  uint64
	curDefDuration uint32
	curDefSize     uint32
	curDefFlags    uint32
	curDecodeTime  uint64

	// Sample offset table
	Samples      [maxSamples]SampleEntry
	NumSamples   int
	activeSample int // cursor into Samples while streaming mdat
	ErrorCode    int
}

func (d *FragmentDemuxer) Reset() {
	d.streamPos = 0
	d.state = stReadHeader8
	d.hdrLen = 0
	d.depth = 0
	d.leafLen = 0
	d.leafRem = 0
	d.MajorBrand = 0
	d.MovieTimescale = 0
	d.NumTracks = 0
	d.curTrackIdx = -1
	d.curMoofOffset = 0
	d.curFragSeq = 0
	d.FragmentCount = 0
	d.curTrafTrackID = 0
	d.curBaseOffset = 0
	d.curDefDuration = 0
	d.curDefSize = 0
	d.curDefFlags = 0
	d.curDecodeTime = 0
	d.NumSamples = 0
	d.activeSample = 0
	d.ErrorCode = 0
}

func (d *FragmentDemuxer) findOrAllocTrack(trackID uint32) int {
	for i := 0; i < d.NumTracks; i++ {
		if d.Tracks[i].TrackID == trackID {
			return i
		}
	}
	if d.NumTracks >= maxTracks {
		return -1
	}
	idx := d.NumTracks
	d.Tracks[idx] = TrackInit{TrackID: trackID}
	d.NumTracks++
	return idx
}

func (d *FragmentDemuxer) findTrack(trackID uint32) int {
	for i := 0; i < d.NumTracks; i++ {
		if d.Tracks[i].TrackID == trackID {
			return i
		}
	}
	return -1
}

func (d *FragmentDemuxer) popCompletedBoxes() {
	for d.depth > 0 {
		top := d.stack[d.depth-1]
		if d.streamPos >= top.EndOffset {
			d.depth--
		} else {
			break
		}
	}
}

func (d *FragmentDemuxer) Feed(chunk []byte) bool {
	i := 0
	for i < len(chunk) && d.ErrorCode == 0 {
		switch d.state {
		case stReadHeader8:
			need := 8 - d.hdrLen
			avail := len(chunk) - i
			if avail < need {
				copy(d.hdrBuf[d.hdrLen:], chunk[i:])
				d.hdrLen += avail
				d.streamPos += uint64(avail)
				return true
			}
			copy(d.hdrBuf[d.hdrLen:], chunk[i:i+need])
			i += need
			d.streamPos += uint64(need)
			d.hdrLen = 8

			size32 := binary.BigEndian.Uint32(d.hdrBuf[0:4])
			boxType := binary.BigEndian.Uint32(d.hdrBuf[4:8])
			if size32 == 1 {
				d.curBox = BoxCursor{
					Type:        boxType,
					StartOffset: d.streamPos - 8,
					HeaderSize:  16,
					IsContainer: isContainerBox(boxType),
				}
				d.state = stReadLargeSize8
				continue
			}
			if size32 < 8 {
				d.ErrorCode = 1
				return false
			}
			d.curBox = BoxCursor{
				Type:        boxType,
				StartOffset: d.streamPos - 8,
				EndOffset:   (d.streamPos - 8) + uint64(size32),
				HeaderSize:  8,
				IsContainer: isContainerBox(boxType),
			}
			d.enterBox()

		case stReadLargeSize8:
			need := 16 - d.hdrLen
			avail := len(chunk) - i
			if avail < need {
				copy(d.hdrBuf[d.hdrLen:], chunk[i:])
				d.hdrLen += avail
				d.streamPos += uint64(avail)
				return true
			}
			copy(d.hdrBuf[d.hdrLen:], chunk[i:i+need])
			i += need
			d.streamPos += uint64(need)
			d.hdrLen = 16

			largeSize := binary.BigEndian.Uint64(d.hdrBuf[8:16])
			if largeSize < 16 {
				d.ErrorCode = 2
				return false
			}
			d.curBox.EndOffset = d.curBox.StartOffset + largeSize
			d.enterBox()

		case stReadPayload:
			avail := uint64(len(chunk) - i)
			take := d.leafRem
			if avail < take {
				take = avail
			}
			takeInt := int(take)
			if d.leafLen < maxLeafBuf {
				room := maxLeafBuf - d.leafLen
				cp := takeInt
				if cp > room {
					cp = room
				}
				copy(d.leafBuf[d.leafLen:], chunk[i:i+cp])
				d.leafLen += cp
			}
			i += takeInt
			d.streamPos += take
			d.leafRem -= take

			if d.leafRem == 0 {
				d.parseLeafBox(d.curBox.Type, d.leafBuf[:d.leafLen])
				d.popCompletedBoxes()
				d.hdrLen = 0
				d.state = stReadHeader8
			}

		case stStreamMdat:
			avail := uint64(len(chunk) - i)
			take := d.leafRem
			if avail < take {
				take = avail
			}
			takeInt := int(take)
			d.consumeMdatBytes(d.streamPos, chunk[i:i+takeInt])
			i += takeInt
			d.streamPos += take
			d.leafRem -= take
			if d.leafRem == 0 {
				d.popCompletedBoxes()
				d.hdrLen = 0
				d.state = stReadHeader8
			}
		}
	}
	return d.ErrorCode == 0
}

func (d *FragmentDemuxer) enterBox() {
	if d.curBox.Type == fccMoof {
		d.curMoofOffset = d.curBox.StartOffset
		d.FragmentCount++
	} else if d.curBox.Type == fccTrak {
		d.curTrackIdx = -1
	}

	if d.curBox.IsContainer {
		if d.depth >= maxBoxDepth {
			d.ErrorCode = 3
			return
		}
		d.stack[d.depth] = d.curBox
		d.depth++
		d.hdrLen = 0
		d.state = stReadHeader8
		if d.curBox.EndOffset == d.streamPos {
			d.popCompletedBoxes()
		}
		return
	}

	payloadLen := d.curBox.EndOffset - d.streamPos
	d.leafLen = 0
	d.leafRem = payloadLen
	if d.curBox.Type == fccMdat {
		if payloadLen == 0 {
			d.popCompletedBoxes()
			d.hdrLen = 0
			d.state = stReadHeader8
		} else {
			d.state = stStreamMdat
		}
		return
	}

	if payloadLen == 0 {
		d.parseLeafBox(d.curBox.Type, nil)
		d.popCompletedBoxes()
		d.hdrLen = 0
		d.state = stReadHeader8
	} else {
		d.state = stReadPayload
	}
}

func (d *FragmentDemuxer) consumeMdatBytes(fileOff uint64, data []byte) {
	pos := 0
	for pos < len(data) {
		curOff := fileOff + uint64(pos)
		for d.activeSample < d.NumSamples {
			s := &d.Samples[d.activeSample]
			sEnd := s.FileOffset + uint64(s.Size)
			if curOff >= sEnd {
				d.activeSample++
				continue
			}
			break
		}
		if d.activeSample >= d.NumSamples {
			return
		}
		s := &d.Samples[d.activeSample]
		if curOff < s.FileOffset {
			skip := s.FileOffset - curOff
			rem := uint64(len(data) - pos)
			if skip >= rem {
				return
			}
			pos += int(skip)
			curOff = s.FileOffset
		}
		sEnd := s.FileOffset + uint64(s.Size)
		availInSample := int(sEnd - curOff)
		rem := len(data) - pos
		if availInSample > rem {
			availInSample = rem
		}
		s.PayloadCRC = crc32.Update(s.PayloadCRC, crc32.IEEETable, data[pos:pos+availInSample])
		s.BytesRead += uint32(availInSample)
		pos += availInSample
		if s.BytesRead >= s.Size {
			d.activeSample++
		}
	}
}

func (d *FragmentDemuxer) parseLeafBox(boxType uint32, p []byte) {
	switch boxType {
	case fccFtyp:
		if len(p) >= 4 {
			d.MajorBrand = binary.BigEndian.Uint32(p[0:4])
		}
	case fccMvhd:
		if len(p) >= 16 {
			ver := p[0]
			if ver == 0 && len(p) >= 20 {
				d.MovieTimescale = binary.BigEndian.Uint32(p[12:16])
			} else if ver == 1 && len(p) >= 28 {
				d.MovieTimescale = binary.BigEndian.Uint32(p[20:24])
			}
		}
	case fccTkhd:
		if len(p) >= 20 {
			ver := p[0]
			var trackID uint32
			if ver == 0 && len(p) >= 24 {
				trackID = binary.BigEndian.Uint32(p[12:16])
			} else if ver == 1 && len(p) >= 32 {
				trackID = binary.BigEndian.Uint32(p[20:24])
			}
			if trackID != 0 {
				d.curTrackIdx = d.findOrAllocTrack(trackID)
			}
		}
	case fccMdhd:
		if d.curTrackIdx >= 0 && len(p) >= 20 {
			ver := p[0]
			if ver == 0 && len(p) >= 20 {
				d.Tracks[d.curTrackIdx].Timescale = binary.BigEndian.Uint32(p[12:16])
			} else if ver == 1 && len(p) >= 28 {
				d.Tracks[d.curTrackIdx].Timescale = binary.BigEndian.Uint32(p[20:24])
			}
		}
	case fccHdlr:
		if d.curTrackIdx >= 0 && len(p) >= 12 {
			d.Tracks[d.curTrackIdx].HandlerType = binary.BigEndian.Uint32(p[8:12])
		}
	case fccStsd:
		d.parseStsd(p)
	case fccTrex:
		if len(p) >= 24 {
			tid := binary.BigEndian.Uint32(p[4:8])
			idx := d.findOrAllocTrack(tid)
			if idx >= 0 {
				d.Tracks[idx].DefaultSampleIndex = binary.BigEndian.Uint32(p[8:12])
				d.Tracks[idx].DefaultDuration = binary.BigEndian.Uint32(p[12:16])
				d.Tracks[idx].DefaultSize = binary.BigEndian.Uint32(p[16:20])
				d.Tracks[idx].DefaultFlags = binary.BigEndian.Uint32(p[20:24])
			}
		}
	case fccMfhd:
		if len(p) >= 8 {
			d.curFragSeq = binary.BigEndian.Uint32(p[4:8])
		}
	case fccTfhd:
		d.parseTfhd(p)
	case fccTfdt:
		if len(p) >= 8 {
			ver := p[0]
			if ver == 0 {
				d.curDecodeTime = uint64(binary.BigEndian.Uint32(p[4:8]))
			} else if ver == 1 && len(p) >= 12 {
				d.curDecodeTime = binary.BigEndian.Uint64(p[4:12])
			}
		}
	case fccTrun:
		d.parseTrun(p)
	}
}

func (d *FragmentDemuxer) parseStsd(p []byte) {
	if d.curTrackIdx < 0 || len(p) < 16 {
		return
	}
	entryCount := binary.BigEndian.Uint32(p[4:8])
	if entryCount == 0 {
		return
	}
	off := 8
	if off+8 > len(p) {
		return
	}
	entrySize := int(binary.BigEndian.Uint32(p[off : off+4]))
	entryType := binary.BigEndian.Uint32(p[off+4 : off+8])
	if entrySize < 8 || off+entrySize > len(p) {
		return
	}
	entry := p[off : off+entrySize]
	tr := &d.Tracks[d.curTrackIdx]

	if entryType == fccAvc1 && len(entry) >= 86 {
		tr.Width = binary.BigEndian.Uint16(entry[32:34])
		tr.Height = binary.BigEndian.Uint16(entry[34:36])
		subOff := 86
		for subOff+8 <= len(entry) {
			sLen := int(binary.BigEndian.Uint32(entry[subOff : subOff+4]))
			sType := binary.BigEndian.Uint32(entry[subOff+4 : subOff+8])
			if sLen < 8 || subOff+sLen > len(entry) {
				break
			}
			if sType == fccAvcC {
				extra := entry[subOff+8 : subOff+sLen]
				if len(extra) > maxCodecExtra {
					extra = extra[:maxCodecExtra]
				}
				tr.CodecExtraLen = uint16(len(extra))
				copy(tr.CodecExtra[:], extra)
				break
			}
			subOff += sLen
		}
	} else if entryType == fccMp4a && len(entry) >= 36 {
		tr.Channels = binary.BigEndian.Uint16(entry[24:26])
		tr.SampleRate = binary.BigEndian.Uint32(entry[32:36]) >> 16
	}
}

func (d *FragmentDemuxer) parseTfhd(p []byte) {
	if len(p) < 8 {
		return
	}
	flags := (uint32(p[1]) << 16) | (uint32(p[2]) << 8) | uint32(p[3])
	tid := binary.BigEndian.Uint32(p[4:8])
	d.curTrafTrackID = tid
	idx := d.findTrack(tid)

	d.curBaseOffset = d.curMoofOffset
	d.curDefDuration = 0
	d.curDefSize = 0
	d.curDefFlags = 0
	if idx >= 0 {
		d.curDefDuration = d.Tracks[idx].DefaultDuration
		d.curDefSize = d.Tracks[idx].DefaultSize
		d.curDefFlags = d.Tracks[idx].DefaultFlags
	}

	off := 8
	if (flags&0x000001) != 0 && off+8 <= len(p) { // base-data-offset-present
		d.curBaseOffset = binary.BigEndian.Uint64(p[off : off+8])
		off += 8
	}
	if (flags&0x000002) != 0 && off+4 <= len(p) { // sample-description-index-present
		off += 4
	}
	if (flags&0x000008) != 0 && off+4 <= len(p) { // default-sample-duration-present
		d.curDefDuration = binary.BigEndian.Uint32(p[off : off+4])
		off += 4
	}
	if (flags&0x000010) != 0 && off+4 <= len(p) { // default-sample-size-present
		d.curDefSize = binary.BigEndian.Uint32(p[off : off+4])
		off += 4
	}
	if (flags&0x000020) != 0 && off+4 <= len(p) { // default-sample-flags-present
		d.curDefFlags = binary.BigEndian.Uint32(p[off : off+4])
		off += 4
	}
}

func (d *FragmentDemuxer) parseTrun(p []byte) {
	if len(p) < 8 {
		return
	}
	ver := p[0]
	flags := (uint32(p[1]) << 16) | (uint32(p[2]) << 8) | uint32(p[3])
	sampleCount := binary.BigEndian.Uint32(p[4:8])

	off := 8
	var dataOffset int32
	if (flags&0x000001) != 0 && off+4 <= len(p) {
		dataOffset = int32(binary.BigEndian.Uint32(p[off : off+4]))
		off += 4
	}
	hasFirstFlags := (flags & 0x000004) != 0
	var firstFlags uint32
	if hasFirstFlags && off+4 <= len(p) {
		firstFlags = binary.BigEndian.Uint32(p[off : off+4])
		off += 4
	}

	curOffset := uint64(int64(d.curBaseOffset) + int64(dataOffset))
	dts := d.curDecodeTime

	for sIdx := uint32(0); sIdx < sampleCount; sIdx++ {
		dur := d.curDefDuration
		sz := d.curDefSize
		sFlags := d.curDefFlags
		if sIdx == 0 && hasFirstFlags {
			sFlags = firstFlags
		}
		var cts int64

		if (flags&0x000100) != 0 && off+4 <= len(p) {
			dur = binary.BigEndian.Uint32(p[off : off+4])
			off += 4
		}
		if (flags&0x000200) != 0 && off+4 <= len(p) {
			sz = binary.BigEndian.Uint32(p[off : off+4])
			off += 4
		}
		if (flags&0x000400) != 0 && off+4 <= len(p) {
			sFlags = binary.BigEndian.Uint32(p[off : off+4])
			off += 4
		}
		if (flags&0x000800) != 0 && off+4 <= len(p) {
			raw := binary.BigEndian.Uint32(p[off : off+4])
			if ver == 0 {
				cts = int64(raw)
			} else {
				cts = int64(int32(raw))
			}
			off += 4
		}

		// ISOBMFF sample_is_non_sync_sample = bit 16 (0x00010000)
		isKey := (sFlags & 0x00010000) == 0

		if d.NumSamples < maxSamples {
			d.Samples[d.NumSamples] = SampleEntry{
				TrackID:    d.curTrafTrackID,
				SeqNum:     d.curFragSeq,
				FileOffset: curOffset,
				Size:       sz,
				DTS:        dts,
				PTS:        int64(dts) + cts,
				Duration:   dur,
				Flags:      sFlags,
				IsKeyframe: isKey,
			}
			d.NumSamples++
		}
		curOffset += uint64(sz)
		dts += uint64(dur)
	}
	d.curDecodeTime = dts
}
