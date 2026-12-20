package main

import "math"

const (
	FrameW  = 128
	FrameH  = 96
	MBCols  = FrameW / 16 // 8
	MBRows  = FrameH / 16 // 6
	NumMBs  = MBCols * MBRows
	ChromaW = FrameW / 2
	ChromaH = FrameH / 2
)

type MBInfo struct {
	IsIntra  bool
	QP       int8
	CBFMask  uint16   // 16 bits for 4x4 luma blocks having coded residuals
	RefIdx   [16]int8 // reference index per 4x4 subblock
	MVx      [16]int16
	MVy      [16]int16
	BSEdgeV  [4][4]uint8 // vertical edge bS [edgeCol 0..3][row 0..3]
	BSEdgeH  [4][4]uint8 // horizontal edge bS [edgeRow 0..3][col 0..3]
}

type YUVFrame struct {
	Y   [FrameW * FrameH]uint8
	Cb  [ChromaW * ChromaH]uint8
	Cr  [ChromaW * ChromaH]uint8
	MBs [NumMBs]MBInfo
}

// Synthesizes a reconstructed YUV 4:2:0 frame exhibiting 4x4/8x8 DCT blocking artifacts
// across smooth regions plus sharp true edges (step >= 90) that the deblocker must preserve.
func synthesizeBlockedFrame(f *YUVFrame, passIdx int32) {
	baseQP := int8(28 + passIdx*4)
	for y := 0; y < FrameH; y++ {
		for x := 0; x < FrameW; x++ {
			// Smooth sky/gradient with slight deterministic texture
			fx := float64(x) / float64(FrameW)
			fy := float64(y) / float64(FrameH)
			val := 75.0 + 95.0*fx + 35.0*math.Sin(fy*5.0+float64(passIdx)*0.3)

			// True high-contrast edge (diagonal building silhouette): step > alpha so preserved!
			if x*3+y*2 > 220 && x < 96 && y > 20 {
				val = 218.0 - 40.0*fy
			} else if x >= 96 && y >= 48 {
				val = 36.0 + 18.0*math.Cos(fx*14.0)
			}

			// Inject deterministic 4x4 and 8x8 DCT quantization blockiness
			bx := (x >> 2) & 3
			by := (y >> 2) & 3
			blkBias := float64(((bx*7 + by*11 + (x>>4)*5 + (y>>4)*3) & 7) - 4)
			qStep := 3.5 + float64(passIdx)*0.8
			q := math.Round(val/(qStep*2.5))*(qStep*2.5) + blkBias*2.2

			qi := clip3(0, 255, int32(q))
			f.Y[y*FrameW+x] = uint8(qi)
		}
	}

	for y := 0; y < ChromaH; y++ {
		for x := 0; x < ChromaW; x++ {
			bx := (x >> 2) & 3
			by := (y >> 2) & 3
			cb := 128 + ((x*3 - y*2) >> 1) + ((bx - by) * 4)
			cr := 128 + ((y*3 + x) >> 2) + ((by - bx) * 3)
			if x*3+y*2 > 110 && x < 48 && y > 10 {
				cb = 92
				cr = 178
			}
			f.Cb[y*ChromaW+x] = uint8(clip3(16, 240, int32(cb)))
			f.Cr[y*ChromaW+x] = uint8(clip3(16, 240, int32(cr)))
		}
	}

	for mby := 0; mby < MBRows; mby++ {
		for mbx := 0; mbx < MBCols; mbx++ {
			mb := &f.MBs[mby*MBCols+mbx]
			// Mix Intra and Inter macroblocks across frame
			mb.IsIntra = ((mbx + mby + int(passIdx)) % 5) == 0
			mb.QP = baseQP + int8(((mbx*3+mby*5)&7)-3)
			if mb.QP < 18 {
				mb.QP = 18
			}
			if mb.QP > 46 {
				mb.QP = 46
			}
			mb.CBFMask = uint16((0xA55A ^ (mbx * 0x131) ^ (mby * 0x77) ^ int(passIdx*0x55)) & 0xFFFF)
			if mb.IsIntra {
				mb.CBFMask |= 0xFFFF
			}
			for sb := 0; sb < 16; sb++ {
				if mb.IsIntra {
					mb.RefIdx[sb] = -1
					mb.MVx[sb] = 0
					mb.MVy[sb] = 0
				} else {
					mb.RefIdx[sb] = int8((mbx + sb) & 1)
					mb.MVx[sb] = int16(((mbx*5 + sb*3) & 15) - 6)
					mb.MVy[sb] = int16(((mby*7 + sb*2) & 15) - 5)
				}
			}
		}
	}
}
