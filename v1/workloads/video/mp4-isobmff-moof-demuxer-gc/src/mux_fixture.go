package main

import (
	"encoding/binary"
	"hash/crc32"
)

type byteWriter struct {
	buf []byte
}

func (w *byteWriter) putU16(v uint16) {
	w.buf = append(w.buf, byte(v>>8), byte(v))
}

func (w *byteWriter) putU32(v uint32) {
	w.buf = append(w.buf, byte(v>>24), byte(v>>16), byte(v>>8), byte(v))
}

func (w *byteWriter) putU64(v uint64) {
	w.buf = append(w.buf,
		byte(v>>56), byte(v>>48), byte(v>>40), byte(v>>32),
		byte(v>>24), byte(v>>16), byte(v>>8), byte(v))
}

func (w *byteWriter) putZeros(n int) {
	for i := 0; i < n; i++ {
		w.buf = append(w.buf, 0)
	}
}

func (w *byteWriter) putBytes(b []byte) {
	w.buf = append(w.buf, b...)
}

func (w *byteWriter) beginBox(fourcc uint32) int {
	start := len(w.buf)
	w.putU32(0)
	w.putU32(fourcc)
	return start
}

func (w *byteWriter) beginFullBox(fourcc uint32, ver byte, flags uint32) int {
	start := w.beginBox(fourcc)
	w.putU32((uint32(ver) << 24) | (flags & 0xFFFFFF))
	return start
}

func (w *byteWriter) endBox(start int) {
	size := uint32(len(w.buf) - start)
	binary.BigEndian.PutUint32(w.buf[start:start+4], size)
}

type ExpectedSample struct {
	TrackID    uint32
	DTS        uint64
	PTS        int64
	IsKeyframe bool
	CRC32      uint32
}

func buildTestFmp4Stream() ([]byte, []ExpectedSample) {
	var w byteWriter
	w.buf = make([]byte, 0, 8192)
	expected := make([]ExpectedSample, 0, 48)

	// 1. ftyp
	bFtyp := w.beginBox(fccFtyp)
	w.putU32(0x69736f35) // iso5
	w.putU32(0x00000200)
	w.putU32(0x69736f36) // iso6
	w.putU32(0x6d703431) // mp41
	w.endBox(bFtyp)

	// 2. free padding box
	bFree := w.beginBox(fccFree)
	w.putU32(0x474c5250)
	w.putU32(0x32303236)
	w.endBox(bFree)

	// 3. moov (init segment: video track 1 @ 90000 Hz + audio track 2 @ 48000 Hz)
	bMoov := w.beginBox(fccMoov)

	bMvhd := w.beginFullBox(fccMvhd, 0, 0)
	w.putU32(0)     // ctime
	w.putU32(0)     // mtime
	w.putU32(90000) // timescale
	w.putU32(0)     // duration
	w.putU32(0x00010000)
	w.putU16(0x0100)
	w.putZeros(10 + 36 + 24 + 4)
	w.putU32(3) // next_track_ID
	w.endBox(bMvhd)

	// Video Track 1
	bTrak1 := w.beginBox(fccTrak)
	bTkhd1 := w.beginFullBox(fccTkhd, 0, 3)
	w.putU32(0)
	w.putU32(0)
	w.putU32(1) // trackID = 1
	w.putU32(0)
	w.putU32(0)
	w.putZeros(8 + 8 + 36)
	w.putU32(1280 << 16)
	w.putU32(720 << 16)
	w.endBox(bTkhd1)

	bMdia1 := w.beginBox(fccMdia)
	bMdhd1 := w.beginFullBox(fccMdhd, 0, 0)
	w.putU32(0)
	w.putU32(0)
	w.putU32(90000) // timescale
	w.putU32(0)
	w.putU32(0x55c40000)
	w.endBox(bMdhd1)

	bHdlr1 := w.beginFullBox(fccHdlr, 0, 0)
	w.putU32(0)
	w.putU32(0x76696465) // "vide"
	w.putZeros(12)
	w.putBytes([]byte("VideoHandler\x00"))
	w.endBox(bHdlr1)

	bMinf1 := w.beginBox(fccMinf)
	bStbl1 := w.beginBox(fccStbl)
	bStsd1 := w.beginFullBox(fccStsd, 0, 0)
	w.putU32(1) // entry_count
	bAvc1 := w.beginBox(fccAvc1)
	w.putZeros(6)
	w.putU16(1)
	w.putZeros(16)
	w.putU16(1280)
	w.putU16(720)
	w.putU32(0x00480000)
	w.putU32(0x00480000)
	w.putU32(0)
	w.putU16(1)
	w.putZeros(32)
	w.putU16(0x0018)
	w.putU16(0xFFFF)
	bAvcC := w.beginBox(fccAvcC)
	w.putBytes([]byte{0x01, 0x64, 0x00, 0x1f, 0xff, 0xe1, 0x00, 0x04, 0x67, 0x64, 0x00, 0x1f, 0x01, 0x00, 0x02, 0x68, 0xeb})
	w.endBox(bAvcC)
	w.endBox(bAvc1)
	w.endBox(bStsd1)
	w.endBox(bStbl1)
	w.endBox(bMinf1)
	w.endBox(bMdia1)
	w.endBox(bTrak1)

	// Audio Track 2
	bTrak2 := w.beginBox(fccTrak)
	bTkhd2 := w.beginFullBox(fccTkhd, 0, 3)
	w.putU32(0)
	w.putU32(0)
	w.putU32(2) // trackID = 2
	w.putZeros(12 + 8 + 8 + 36 + 8)
	w.endBox(bTkhd2)

	bMdia2 := w.beginBox(fccMdia)
	bMdhd2 := w.beginFullBox(fccMdhd, 0, 0)
	w.putU32(0)
	w.putU32(0)
	w.putU32(48000)
	w.putU32(0)
	w.putU32(0x55c40000)
	w.endBox(bMdhd2)

	bHdlr2 := w.beginFullBox(fccHdlr, 0, 0)
	w.putU32(0)
	w.putU32(0x736f756e) // "soun"
	w.putZeros(12)
	w.putBytes([]byte("SoundHandler\x00"))
	w.endBox(bHdlr2)

	bMinf2 := w.beginBox(fccMinf)
	bStbl2 := w.beginBox(fccStbl)
	bStsd2 := w.beginFullBox(fccStsd, 0, 0)
	w.putU32(1)
	bMp4a := w.beginBox(fccMp4a)
	w.putZeros(6)
	w.putU16(1)
	w.putZeros(8)
	w.putU16(2)  // channels
	w.putU16(16) // sampleSize
	w.putU32(0)
	w.putU32(48000 << 16)
	w.endBox(bMp4a)
	w.endBox(bStsd2)
	w.endBox(bStbl2)
	w.endBox(bMinf2)
	w.endBox(bMdia2)
	w.endBox(bTrak2)

	bMvex := w.beginBox(fccMvex)
	bTrex1 := w.beginFullBox(fccTrex, 0, 0)
	w.putU32(1)
	w.putU32(1)
	w.putU32(3000)
	w.putU32(128)
	w.putU32(0x01010000)
	w.endBox(bTrex1)

	bTrex2 := w.beginFullBox(fccTrex, 0, 0)
	w.putU32(2)
	w.putU32(1)
	w.putU32(1024)
	w.putU32(64)
	w.putU32(0x02000000)
	w.endBox(bTrex2)
	w.endBox(bMvex)

	w.endBox(bMoov)

	// 4. Four media fragments (styp + moof + mdat)
	ctsPattern := [6]int32{6000, 0, 3000, -3000, 6000, 0}
	var vidDts, audDts uint64

	for frag := uint32(1); frag <= 4; frag++ {
		bStyp := w.beginBox(fccStyp)
		w.putU32(0x6d736468)
		w.putU32(0)
		w.putU32(0x6d736468)
		w.putU32(0x6d736978)
		w.endBox(bStyp)

		if frag == 3 {
			bUuid := w.beginBox(fccUuid)
			w.putBytes([]byte("0123456789ABCDEFemsg-metadata"))
			w.endBox(bUuid)
		}

		var vidPayloads [6][]byte
		var audPayloads [4][]byte
		var totalMdatPayload uint32

		for s := 0; s < 6; s++ {
			sz := 96 + ((int(frag)*17 + s*23) & 63)
			buf := make([]byte, sz)
			for k := 0; k < sz; k++ {
				buf[k] = byte((int(frag)*37 + s*53 + k*11) ^ (k >> 2))
			}
			vidPayloads[s] = buf
			totalMdatPayload += uint32(sz)
		}
		for s := 0; s < 4; s++ {
			sz := 48 + ((int(frag)*13 + s*19) & 31)
			buf := make([]byte, sz)
			for k := 0; k < sz; k++ {
				buf[k] = byte((int(frag)*71 + s*29 + k*7) ^ 0xA5)
			}
			audPayloads[s] = buf
			totalMdatPayload += uint32(sz)
		}

		moofStart := w.beginBox(fccMoof)
		bMfhd := w.beginFullBox(fccMfhd, 0, 0)
		w.putU32(frag)
		w.endBox(bMfhd)

		// Video traf
		bTraf1 := w.beginBox(fccTraf)
		bTfhd1 := w.beginFullBox(fccTfhd, 0, 0x020008)
		w.putU32(1)
		w.putU32(3000)
		w.endBox(bTfhd1)

		bTfdt1 := w.beginFullBox(fccTfdt, 1, 0)
		w.putU64(vidDts)
		w.endBox(bTfdt1)

		bTrun1 := w.beginFullBox(fccTrun, 1, 0x000e05)
		w.putU32(6)
		vidDataOffsetPos := len(w.buf)
		w.putU32(0)
		w.putU32(0x02000000)
		for s := 0; s < 6; s++ {
			sz := uint32(len(vidPayloads[s]))
			flags := uint32(0x01010000)
			if s == 0 {
				flags = 0x02000000
			}
			cts := ctsPattern[s]
			w.putU32(sz)
			w.putU32(flags)
			w.putU32(uint32(cts))

			expected = append(expected, ExpectedSample{
				TrackID:    1,
				DTS:        vidDts,
				PTS:        int64(vidDts) + int64(cts),
				IsKeyframe: s == 0,
				CRC32:      crc32.ChecksumIEEE(vidPayloads[s]),
			})
			vidDts += 3000
		}
		w.endBox(bTrun1)
		w.endBox(bTraf1)

		// Audio traf
		bTraf2 := w.beginBox(fccTraf)
		bTfhd2 := w.beginFullBox(fccTfhd, 0, 0x020000)
		w.putU32(2)
		w.endBox(bTfhd2)

		bTfdt2 := w.beginFullBox(fccTfdt, 0, 0)
		w.putU32(uint32(audDts))
		w.endBox(bTfdt2)

		bTrun2 := w.beginFullBox(fccTrun, 0, 0x000201)
		w.putU32(4)
		audDataOffsetPos := len(w.buf)
		w.putU32(0)
		for s := 0; s < 4; s++ {
			w.putU32(uint32(len(audPayloads[s])))
			expected = append(expected, ExpectedSample{
				TrackID:    2,
				DTS:        audDts,
				PTS:        int64(audDts),
				IsKeyframe: true,
				CRC32:      crc32.ChecksumIEEE(audPayloads[s]),
			})
			audDts += 1024
		}
		w.endBox(bTrun2)
		w.endBox(bTraf2)
		w.endBox(moofStart)

		mdatHeaderLen := 8
		if frag == 2 {
			mdatHeaderLen = 16
		}
		mdatStart := len(w.buf)
		vidDataOff := uint32((mdatStart + mdatHeaderLen) - moofStart)
		var vidBytes uint32
		for s := 0; s < 6; s++ {
			vidBytes += uint32(len(vidPayloads[s]))
		}
		audDataOff := vidDataOff + vidBytes

		binary.BigEndian.PutUint32(w.buf[vidDataOffsetPos:vidDataOffsetPos+4], vidDataOff)
		binary.BigEndian.PutUint32(w.buf[audDataOffsetPos:audDataOffsetPos+4], audDataOff)

		if frag == 2 {
			w.putU32(1)
			w.putU32(fccMdat)
			w.putU64(uint64(16) + uint64(totalMdatPayload))
		} else {
			w.putU32(8 + totalMdatPayload)
			w.putU32(fccMdat)
		}
		for s := 0; s < 6; s++ {
			w.putBytes(vidPayloads[s])
		}
		for s := 0; s < 4; s++ {
			w.putBytes(audPayloads[s])
		}
	}

	return w.buf, expected
}
