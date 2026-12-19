package main

import "math"

const maxIonBuf = 65536

type IonWriter struct {
	buf [maxIonBuf]byte
	pos int
}

func (w *IonWriter) Reset() {
	w.pos = 0
}

func (w *IonWriter) Bytes() []byte {
	return w.buf[:w.pos]
}

func (w *IonWriter) WriteBVM() {
	w.writeByte(0xE0)
	w.writeByte(0x01)
	w.writeByte(0x00)
	w.writeByte(0xEA)
}

func (w *IonWriter) WriteNopPad(totalBytes int) {
	if totalBytes <= 0 {
		return
	}
	if totalBytes == 1 {
		w.writeByte(0x00)
		return
	}
	extra := totalBytes - 1
	if extra <= 13 {
		w.writeByte(byte(extra))
		for i := 0; i < extra; i++ {
			w.writeByte(0x00)
		}
		return
	}
	var vbuf [8]byte
	vn := encodeVarUInt(uint64(extra), vbuf[:])
	// total extra bytes after 0x0E + VarUInt
	w.writeByte(0x0E)
	w.writeRaw(vbuf[:vn])
	for i := 0; i < extra; i++ {
		w.writeByte(0x00)
	}
}

func (w *IonWriter) writeByte(b byte) {
	if w.pos < maxIonBuf {
		w.buf[w.pos] = b
		w.pos++
	}
}

func (w *IonWriter) writeRaw(p []byte) {
	if w.pos+len(p) <= maxIonBuf {
		copy(w.buf[w.pos:], p)
		w.pos += len(p)
	}
}

func encodeVarUInt(v uint64, dst []byte) int {
	var tmp [10]byte
	n := 0
	for {
		tmp[n] = byte(v & 0x7F)
		v >>= 7
		n++
		if v == 0 {
			break
		}
	}
	for i := 0; i < n; i++ {
		b := tmp[n-1-i]
		if i == n-1 {
			b |= 0x80
		}
		dst[i] = b
	}
	return n
}

func encodeVarInt(v int64, dst []byte) int {
	neg := v < 0
	var mag uint64
	if neg {
		mag = uint64(-v)
	} else {
		mag = uint64(v)
	}
	var tmp [10]byte
	n := 0
	// Lowest 7 bits first; MSB of highest byte has sign bit (0x40) if it fits in 6 bits.
	for {
		tmp[n] = byte(mag & 0x7F)
		mag >>= 7
		n++
		if mag == 0 {
			break
		}
	}
	// If top byte has bit 6 (0x40) set, need an extra leading sign-only byte.
	if (tmp[n-1] & 0x40) != 0 {
		tmp[n] = 0
		n++
	}
	if neg {
		tmp[n-1] |= 0x40
	}
	for i := 0; i < n; i++ {
		b := tmp[n-1-i]
		if i == n-1 {
			b |= 0x80
		}
		dst[i] = b
	}
	return n
}

func encodeUIntBE(v uint64, dst []byte) int {
	if v == 0 {
		return 0
	}
	var tmp [8]byte
	n := 0
	for v > 0 {
		tmp[n] = byte(v & 0xFF)
		v >>= 8
		n++
	}
	for i := 0; i < n; i++ {
		dst[i] = tmp[n-1-i]
	}
	return n
}

func (w *IonWriter) writeHeader(tid uint8, length int) {
	if length < 14 {
		w.writeByte((tid << 4) | uint8(length))
		return
	}
	w.writeByte((tid << 4) | 14)
	var vbuf [10]byte
	vn := encodeVarUInt(uint64(length), vbuf[:])
	w.writeRaw(vbuf[:vn])
}

func (w *IonWriter) WriteSymbolTable(st *SymbolTable) {
	// Encode $ion_symbol_table::{ imports:[...], symbols:[...] }
	var body [8192]byte
	bw := IonWriter{}
	bw.Reset()

	// imports field (SID 6)
	if st.NumImp > 0 {
		var impList IonWriter
		impList.Reset()
		for i := 0; i < st.NumImp; i++ {
			imp := st.Imports[i]
			var impStruct IonWriter
			impStruct.Reset()
			impStruct.writeVarUIntField(SidName)
			impStruct.writeString(imp.Name)
			impStruct.writeVarUIntField(SidVersion)
			impStruct.writeUIntVal(false, uint64(imp.Version))
			impStruct.writeVarUIntField(SidMaxID)
			impStruct.writeUIntVal(false, uint64(imp.MaxID))
			impList.writeHeader(13, impStruct.pos)
			impList.writeRaw(impStruct.Bytes())
		}
		bw.writeVarUIntField(SidImports)
		bw.writeHeader(11, impList.pos)
		bw.writeRaw(impList.Bytes())
	}

	// symbols field (SID 7)
	if st.Count >= st.LocalIdx {
		var symList IonWriter
		symList.Reset()
		for sid := st.LocalIdx; sid <= st.Count; sid++ {
			symList.writeString(st.Syms[sid])
		}
		bw.writeVarUIntField(SidSymbols)
		bw.writeHeader(11, symList.pos)
		bw.writeRaw(symList.Bytes())
	}

	// Wrap struct in annotation SID 3 ($ion_symbol_table)
	var structBuf [8192]byte
	sw := IonWriter{}
	sw.Reset()
	sw.writeHeader(13, bw.pos)
	sw.writeRaw(bw.Bytes())
	copy(structBuf[:], sw.Bytes())

	var annotBuf [16]byte
	an := encodeVarUInt(SidIonSymbolTable, annotBuf[:])
	var abuf [16]byte
	aln := encodeVarUInt(uint64(an), abuf[:])

	total := aln + an + sw.pos
	copy(body[:], abuf[:aln])
	copy(body[aln:], annotBuf[:an])
	copy(body[aln+an:], structBuf[:sw.pos])

	w.writeHeader(14, total)
	w.writeRaw(body[:total])
}

func (w *IonWriter) writeVarUIntField(sid uint32) {
	var vbuf [8]byte
	n := encodeVarUInt(uint64(sid), vbuf[:])
	w.writeRaw(vbuf[:n])
}

func (w *IonWriter) writeString(s string) {
	w.writeHeader(8, len(s))
	w.writeRaw([]byte(s))
}

func (w *IonWriter) writeUIntVal(neg bool, mag uint64) {
	if mag == 0 {
		w.writeByte(0x20)
		return
	}
	var b [8]byte
	n := encodeUIntBE(mag, b[:])
	tid := uint8(2)
	if neg {
		tid = 3
	}
	w.writeHeader(tid, n)
	w.writeRaw(b[:n])
}

func (w *IonWriter) WriteValue(st *SymbolTable, v IonVal) {
	if len(v.Annotations) > 0 {
		var inner IonWriter
		inner.Reset()
		vNoAnn := v
		vNoAnn.Annotations = nil
		inner.WriteValue(st, vNoAnn)

		var annBytes [128]byte
		ap := 0
		for i := 0; i < len(v.Annotations); i++ {
			sid, _ := st.Intern(v.Annotations[i])
			ap += encodeVarUInt(uint64(sid), annBytes[ap:])
		}
		var alenBuf [8]byte
		aln := encodeVarUInt(uint64(ap), alenBuf[:])
		w.writeHeader(14, aln+ap+inner.pos)
		w.writeRaw(alenBuf[:aln])
		w.writeRaw(annBytes[:ap])
		w.writeRaw(inner.Bytes())
		return
	}

	switch v.Type {
	case IonNull:
		w.writeByte((v.NullType << 4) | 0x0F)
	case IonBool:
		if v.B {
			w.writeByte(0x11)
		} else {
			w.writeByte(0x10)
		}
	case IonInt:
		w.writeUIntVal(v.NegBig, v.U64)
	case IonFloat:
		if v.F64 == 0.0 && !math.Signbit(v.F64) {
			w.writeByte(0x40)
		} else {
			w.writeByte(0x48)
			bits := math.Float64bits(v.F64)
			var b [8]byte
			for i := 0; i < 8; i++ {
				b[7-i] = byte(bits >> (i * 8))
			}
			w.writeRaw(b[:])
		}
	case IonDecimal:
		if len(v.Dec.Coeff) == 0 && v.Dec.Exp == 0 && !v.Dec.Neg {
			w.writeByte(0x50)
			return
		}
		var dbuf [64]byte
		dp := encodeVarInt(int64(v.Dec.Exp), dbuf[:])
		// Encode signed magnitude Int (MSB is sign bit 0x80)
		if len(v.Dec.Coeff) > 0 {
			c0 := v.Dec.Coeff[0]
			if (c0 & 0x80) != 0 {
				if v.Dec.Neg {
					dbuf[dp] = 0x80
				} else {
					dbuf[dp] = 0x00
				}
				dp++
				copy(dbuf[dp:], v.Dec.Coeff)
				dp += len(v.Dec.Coeff)
			} else {
				copy(dbuf[dp:], v.Dec.Coeff)
				if v.Dec.Neg {
					dbuf[dp] |= 0x80
				}
				dp += len(v.Dec.Coeff)
			}
		} else if v.Dec.Neg {
			dbuf[dp] = 0x80
			dp++
		}
		w.writeHeader(5, dp)
		w.writeRaw(dbuf[:dp])
	case IonTimestamp:
		var tbuf [48]byte
		tp := encodeVarInt(int64(v.TS.OffsetMin), tbuf[:])
		tp += encodeVarUInt(uint64(v.TS.Year), tbuf[tp:])
		tp += encodeVarUInt(uint64(v.TS.Month), tbuf[tp:])
		tp += encodeVarUInt(uint64(v.TS.Day), tbuf[tp:])
		tp += encodeVarUInt(uint64(v.TS.Hour), tbuf[tp:])
		tp += encodeVarUInt(uint64(v.TS.Minute), tbuf[tp:])
		tp += encodeVarUInt(uint64(v.TS.Second), tbuf[tp:])
		if v.TS.FracExp != 0 || v.TS.FracCoeff != 0 {
			tp += encodeVarInt(int64(v.TS.FracExp), tbuf[tp:])
			// Signed-magnitude frac coeff
			var mag uint64
			neg := v.TS.FracCoeff < 0
			if neg {
				mag = uint64(-v.TS.FracCoeff)
			} else {
				mag = uint64(v.TS.FracCoeff)
			}
			var cb [8]byte
			cn := encodeUIntBE(mag, cb[:])
			if cn > 0 {
				if (cb[0] & 0x80) != 0 {
					if neg {
						tbuf[tp] = 0x80
					} else {
						tbuf[tp] = 0x00
					}
					tp++
				} else if neg {
					cb[0] |= 0x80
				}
				copy(tbuf[tp:], cb[:cn])
				tp += cn
			}
		}
		w.writeHeader(6, tp)
		w.writeRaw(tbuf[:tp])
	case IonSymbol:
		sid := v.SymID
		if sid == 0 {
			sid, _ = st.Intern(v.Sym)
		}
		var b [8]byte
		n := encodeUIntBE(uint64(sid), b[:])
		w.writeHeader(7, n)
		w.writeRaw(b[:n])
	case IonString:
		w.writeString(v.Str)
	case IonClob:
		w.writeHeader(9, len(v.Bytes))
		w.writeRaw(v.Bytes)
	case IonBlob:
		w.writeHeader(10, len(v.Bytes))
		w.writeRaw(v.Bytes)
	case IonList, IonSExp:
		var sub IonWriter
		sub.Reset()
		for i := 0; i < len(v.Items); i++ {
			sub.WriteValue(st, v.Items[i])
		}
		tid := uint8(11)
		if v.Type == IonSExp {
			tid = 12
		}
		w.writeHeader(tid, sub.pos)
		w.writeRaw(sub.Bytes())
	case IonStruct:
		var sub IonWriter
		sub.Reset()
		for i := 0; i < len(v.Fields); i++ {
			sid := v.Fields[i].KeyID
			if sid == 0 {
				sid, _ = st.Intern(v.Fields[i].Key)
			}
			sub.writeVarUIntField(sid)
			sub.WriteValue(st, v.Fields[i].Val)
		}
		w.writeHeader(13, sub.pos)
		w.writeRaw(sub.Bytes())
	}
}

type IonReader struct {
	data []byte
	pos  int
	st   SymbolTable
	// Pre-allocated arena pools so Decode makes zero unbounded heap allocations
	valPool   [2048]IonVal
	valTop    int
	fieldPool [2048]IonField
	fieldTop  int
	strPool   [512]string
	strTop    int
	bytePool  [8192]byte
	byteTop   int
}

func (r *IonReader) Reset(b []byte) {
	r.data = b
	r.pos = 0
	r.st.ResetToSystem()
	r.valTop = 0
	r.fieldTop = 0
	r.strTop = 0
	r.byteTop = 0
}

func (r *IonReader) readVarUInt(end int) (uint64, bool) {
	var v uint64
	for r.pos < end {
		b := r.data[r.pos]
		r.pos++
		v = (v << 7) | uint64(b&0x7F)
		if (b & 0x80) != 0 {
			return v, true
		}
	}
	return 0, false
}

func (r *IonReader) readVarInt(end int) (int64, bool) {
	if r.pos >= end {
		return 0, false
	}
	b := r.data[r.pos]
	r.pos++
	neg := (b & 0x40) != 0
	v := uint64(b & 0x3F)
	if (b & 0x80) == 0 {
		for r.pos < end {
			b2 := r.data[r.pos]
			r.pos++
			v = (v << 7) | uint64(b2&0x7F)
			if (b2 & 0x80) != 0 {
				break
			}
		}
	}
	if neg {
		return -int64(v), true
	}
	return int64(v), true
}

func (r *IonReader) readLength(lNib uint8, end int) (int, bool) {
	if lNib < 14 {
		return int(lNib), true
	}
	if lNib == 14 {
		v, ok := r.readVarUInt(end)
		if !ok {
			return 0, false
		}
		return int(v), true
	}
	return 0, true
}

func (r *IonReader) readUIntBE(n int) uint64 {
	var v uint64
	for i := 0; i < n; i++ {
		v = (v << 8) | uint64(r.data[r.pos+i])
	}
	r.pos += n
	return v
}

func (r *IonReader) allocBytes(n int) ([]byte, bool) {
	if r.byteTop+n > len(r.bytePool) {
		return nil, false
	}
	s := r.bytePool[r.byteTop : r.byteTop+n]
	r.byteTop += n
	return s, true
}

func (r *IonReader) allocVals(n int) ([]IonVal, bool) {
	if r.valTop+n > len(r.valPool) {
		return nil, false
	}
	s := r.valPool[r.valTop : r.valTop+n]
	r.valTop += n
	return s, true
}

func (r *IonReader) allocFields(n int) ([]IonField, bool) {
	if r.fieldTop+n > len(r.fieldPool) {
		return nil, false
	}
	s := r.fieldPool[r.fieldTop : r.fieldTop+n]
	r.fieldTop += n
	return s, true
}

func (r *IonReader) allocStrs(n int) ([]string, bool) {
	if r.strTop+n > len(r.strPool) {
		return nil, false
	}
	s := r.strPool[r.strTop : r.strTop+n]
	r.strTop += n
	return s, true
}

func (r *IonReader) ReadValue(end int) (IonVal, bool) {
	for {
		if r.pos >= end {
			return IonVal{}, false
		}
		// Check for BVM 0xE0 0x01 0x00 0xEA
		if r.pos+4 <= end && r.data[r.pos] == 0xE0 && r.data[r.pos+1] == 0x01 && r.data[r.pos+2] == 0x00 && r.data[r.pos+3] == 0xEA {
			r.pos += 4
			r.st.ResetToSystem()
			continue
		}

		hdr := r.data[r.pos]
		r.pos++
		tid := hdr >> 4
		lnib := hdr & 0x0F

		// NOP Pad: TID=0 and L < 15
		if tid == 0 && lnib != 15 {
			plen, ok := r.readLength(lnib, end)
			if !ok || r.pos+plen > end {
				return IonVal{}, false
			}
			r.pos += plen
			continue
		}

		if lnib == 15 {
			return IonVal{Type: IonNull, NullType: tid}, true
		}

		vlen, ok := r.readLength(lnib, end)
		if !ok {
			return IonVal{}, false
		}
		if tid != 1 && tid != 2 && tid != 3 && tid != 4 && r.pos+vlen > end {
			return IonVal{}, false
		}

		switch tid {
		case 1:
			return IonVal{Type: IonBool, B: lnib == 1}, true
		case 2, 3:
			if r.pos+vlen > end {
				return IonVal{}, false
			}
			mag := r.readUIntBE(vlen)
			return IonVal{Type: IonInt, NegBig: tid == 3, U64: mag}, true
		case 4:
			if vlen == 0 {
				return IonVal{Type: IonFloat, F64: 0.0}, true
			}
			if r.pos+vlen > end {
				return IonVal{}, false
			}
			if vlen == 4 {
				bits := uint32(r.readUIntBE(4))
				return IonVal{Type: IonFloat, F64: float64(math.Float32frombits(bits))}, true
			}
			if vlen == 8 {
				bits := r.readUIntBE(8)
				return IonVal{Type: IonFloat, F64: math.Float64frombits(bits)}, true
			}
			return IonVal{}, false
		case 5:
			dEnd := r.pos + vlen
			if vlen == 0 {
				return IonVal{Type: IonDecimal}, true
			}
			exp, ok2 := r.readVarInt(dEnd)
			if !ok2 {
				return IonVal{}, false
			}
			cLen := dEnd - r.pos
			var neg bool
			var coeff []byte
			if cLen > 0 {
				raw := r.data[r.pos:dEnd]
				neg = (raw[0] & 0x80) != 0
				if (raw[0]&0x7F) == 0 && len(raw) > 1 {
					coeff, ok2 = r.allocBytes(len(raw) - 1)
					if !ok2 {
						return IonVal{}, false
					}
					copy(coeff, raw[1:])
				} else {
					coeff, ok2 = r.allocBytes(len(raw))
					if !ok2 {
						return IonVal{}, false
					}
					copy(coeff, raw)
					coeff[0] &= 0x7F
				}
				r.pos = dEnd
			}
			return IonVal{Type: IonDecimal, Dec: IonDecimalVal{Neg: neg, Exp: int32(exp), Coeff: coeff}}, true
		case 6:
			tEnd := r.pos + vlen
			offMin, ok1 := r.readVarInt(tEnd)
			year, ok2 := r.readVarUInt(tEnd)
			if !ok1 || !ok2 {
				return IonVal{}, false
			}
			ts := IonTimestampVal{OffsetMin: int32(offMin), Year: uint16(year)}
			if r.pos < tEnd {
				m, _ := r.readVarUInt(tEnd)
				ts.Month = uint8(m)
			}
			if r.pos < tEnd {
				d, _ := r.readVarUInt(tEnd)
				ts.Day = uint8(d)
			}
			if r.pos < tEnd {
				hr, _ := r.readVarUInt(tEnd)
				ts.Hour = uint8(hr)
			}
			if r.pos < tEnd {
				mn, _ := r.readVarUInt(tEnd)
				ts.Minute = uint8(mn)
			}
			if r.pos < tEnd {
				sc, _ := r.readVarUInt(tEnd)
				ts.Second = uint8(sc)
			}
			if r.pos < tEnd {
				fe, _ := r.readVarInt(tEnd)
				ts.FracExp = int32(fe)
				if r.pos < tEnd {
					fLen := tEnd - r.pos
					raw := r.data[r.pos:tEnd]
					neg := (raw[0] & 0x80) != 0
					var mag uint64
					for i := 0; i < fLen; i++ {
						b := raw[i]
						if i == 0 {
							b &= 0x7F
						}
						mag = (mag << 8) | uint64(b)
					}
					if neg {
						ts.FracCoeff = -int64(mag)
					} else {
						ts.FracCoeff = int64(mag)
					}
					r.pos = tEnd
				}
			}
			return IonVal{Type: IonTimestamp, TS: ts}, true
		case 7:
			sid := uint32(r.readUIntBE(vlen))
			sym, ok2 := r.st.Lookup(sid)
			if !ok2 {
				sym = ""
			}
			return IonVal{Type: IonSymbol, Sym: sym, SymID: sid}, true
		case 8:
			s := string(r.data[r.pos : r.pos+vlen])
			r.pos += vlen
			return IonVal{Type: IonString, Str: s}, true
		case 9, 10:
			bs, ok2 := r.allocBytes(vlen)
			if !ok2 {
				return IonVal{}, false
			}
			copy(bs, r.data[r.pos:r.pos+vlen])
			r.pos += vlen
			tp := IonBlob
			if tid == 9 {
				tp = IonClob
			}
			return IonVal{Type: tp, Bytes: bs}, true
		case 11, 12:
			subEnd := r.pos + vlen
			var tmp [64]IonVal
			cnt := 0
			for r.pos < subEnd {
				it, ok2 := r.ReadValue(subEnd)
				if !ok2 || cnt >= len(tmp) {
					return IonVal{}, false
				}
				tmp[cnt] = it
				cnt++
			}
			items, ok2 := r.allocVals(cnt)
			if !ok2 {
				return IonVal{}, false
			}
			copy(items, tmp[:cnt])
			tp := IonList
			if tid == 12 {
				tp = IonSExp
			}
			return IonVal{Type: tp, Items: items}, true
		case 13:
			subEnd := r.pos + vlen
			var tmp [64]IonField
			cnt := 0
			for r.pos < subEnd {
				sid, ok1 := r.readVarUInt(subEnd)
				if !ok1 {
					return IonVal{}, false
				}
				fv, ok2 := r.ReadValue(subEnd)
				if !ok2 || cnt >= len(tmp) {
					return IonVal{}, false
				}
				kname, _ := r.st.Lookup(uint32(sid))
				tmp[cnt] = IonField{Key: kname, KeyID: uint32(sid), Val: fv}
				cnt++
			}
			fields, ok2 := r.allocFields(cnt)
			if !ok2 {
				return IonVal{}, false
			}
			copy(fields, tmp[:cnt])
			return IonVal{Type: IonStruct, Fields: fields}, true
		case 14:
			wrapEnd := r.pos + vlen
			alen, ok1 := r.readVarUInt(wrapEnd)
			if !ok1 {
				return IonVal{}, false
			}
			annEnd := r.pos + int(alen)
			if annEnd > wrapEnd {
				return IonVal{}, false
			}
			var annNames [8]string
			var annSIDs [8]uint32
			acnt := 0
			for r.pos < annEnd {
				sid, ok2 := r.readVarUInt(annEnd)
				if !ok2 || acnt >= 8 {
					return IonVal{}, false
				}
				nm, _ := r.st.Lookup(uint32(sid))
				annNames[acnt] = nm
				annSIDs[acnt] = uint32(sid)
				acnt++
			}
			inner, ok3 := r.ReadValue(wrapEnd)
			if !ok3 {
				return IonVal{}, false
			}
			// Handle local symbol table ($ion_symbol_table / SID 3)
			if acnt == 1 && annSIDs[0] == SidIonSymbolTable && inner.Type == IonStruct {
				r.applyLocalSymTab(inner)
				continue
			}
			anns, ok4 := r.allocStrs(acnt)
			if !ok4 {
				return IonVal{}, false
			}
			copy(anns, annNames[:acnt])
			inner.Annotations = anns
			return inner, true
		default:
			return IonVal{}, false
		}
	}
}

func (r *IonReader) applyLocalSymTab(stVal IonVal) {
	r.st.ResetToSystem()
	for i := 0; i < len(stVal.Fields); i++ {
		f := stVal.Fields[i]
		if f.KeyID == SidImports && f.Val.Type == IonList {
			for j := 0; j < len(f.Val.Items); j++ {
				imp := f.Val.Items[j]
				if imp.Type != IonStruct {
					continue
				}
				var name string
				var ver, maxID int32
				for k := 0; k < len(imp.Fields); k++ {
					if imp.Fields[k].KeyID == SidName {
						name = imp.Fields[k].Val.Str
					} else if imp.Fields[k].KeyID == SidVersion {
						ver = int32(imp.Fields[k].Val.U64)
					} else if imp.Fields[k].KeyID == SidMaxID {
						maxID = int32(imp.Fields[k].Val.U64)
					}
				}
				r.st.AddImport(name, ver, maxID)
			}
		} else if f.KeyID == SidSymbols && f.Val.Type == IonList {
			for j := 0; j < len(f.Val.Items); j++ {
				if f.Val.Items[j].Type == IonString {
					r.st.AddLocalSymbol(f.Val.Items[j].Str)
				}
			}
		}
	}
}
