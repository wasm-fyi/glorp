package main

import "math"

type RosHeader struct {
	Sec     int32
	Nanosec uint32
	FrameID string
}

type Vector3 struct {
	X float64
	Y float64
	Z float64
}

type Quaternion struct {
	X float64
	Y float64
	Z float64
	W float64
}

type OdometryMsg struct {
	Header      RosHeader
	ChildFrame  string
	SeqFlags    uint8
	Active      bool
	ChannelID   uint16
	Pos         Vector3
	Ori         Quaternion
	LinearVel   Vector3
	AngularVel  Vector3
	Covariance  [12]float64
	RangesCount int
	Ranges      [32]float32
	TagsCount   int
	Tags        [6]string
}

func (m *OdometryMsg) Encode(e *CdrEncoder) {
	// RosHeader
	e.WriteInt32(m.Header.Sec)
	e.WriteUint32(m.Header.Nanosec)
	e.WriteString(m.Header.FrameID)

	// ChildFrame followed by 1-byte and 2-byte fields to stress 1/2/4/8 alignment transitions
	e.WriteString(m.ChildFrame)
	e.WriteUint8(m.SeqFlags)
	e.WriteBool(m.Active)
	e.WriteUint16(m.ChannelID)

	// Vector3 + Quaternion (requires 8-byte natural alignment!)
	e.WriteFloat64(m.Pos.X)
	e.WriteFloat64(m.Pos.Y)
	e.WriteFloat64(m.Pos.Z)

	e.WriteFloat64(m.Ori.X)
	e.WriteFloat64(m.Ori.Y)
	e.WriteFloat64(m.Ori.Z)
	e.WriteFloat64(m.Ori.W)

	e.WriteFloat64(m.LinearVel.X)
	e.WriteFloat64(m.LinearVel.Y)
	e.WriteFloat64(m.LinearVel.Z)

	e.WriteFloat64(m.AngularVel.X)
	e.WriteFloat64(m.AngularVel.Y)
	e.WriteFloat64(m.AngularVel.Z)

	for i := 0; i < 12; i++ {
		e.WriteFloat64(m.Covariance[i])
	}

	e.WriteUint32(uint32(m.RangesCount))
	for i := 0; i < m.RangesCount; i++ {
		e.WriteFloat32(m.Ranges[i])
	}

	e.WriteUint32(uint32(m.TagsCount))
	for i := 0; i < m.TagsCount; i++ {
		e.WriteString(m.Tags[i])
	}
}

func bytesEqualStr(b []byte, s string) bool {
	if len(b) != len(s) {
		return false
	}
	for i := 0; i < len(b); i++ {
		if b[i] != s[i] {
			return false
		}
	}
	return true
}

func DecodeAndVerifyOdometry(d *CdrDecoder, orig *OdometryMsg) bool {
	var strBuf [64]byte

	sec, ok := d.ReadInt32()
	if !ok || sec != orig.Header.Sec {
		return false
	}
	nsec, ok := d.ReadUint32()
	if !ok || nsec != orig.Header.Nanosec {
		return false
	}
	n, ok := d.ReadString(strBuf[:])
	if !ok || !bytesEqualStr(strBuf[:n], orig.Header.FrameID) {
		return false
	}

	n, ok = d.ReadString(strBuf[:])
	if !ok || !bytesEqualStr(strBuf[:n], orig.ChildFrame) {
		return false
	}
	flags, ok := d.ReadUint8()
	if !ok || flags != orig.SeqFlags {
		return false
	}
	active, ok := d.ReadBool()
	if !ok || active != orig.Active {
		return false
	}
	ch, ok := d.ReadUint16()
	if !ok || ch != orig.ChannelID {
		return false
	}

	expectedF64 := [13]float64{
		orig.Pos.X, orig.Pos.Y, orig.Pos.Z,
		orig.Ori.X, orig.Ori.Y, orig.Ori.Z, orig.Ori.W,
		orig.LinearVel.X, orig.LinearVel.Y, orig.LinearVel.Z,
		orig.AngularVel.X, orig.AngularVel.Y, orig.AngularVel.Z,
	}
	for i := 0; i < 13; i++ {
		v, ok := d.ReadFloat64()
		if !ok || math.Float64bits(v) != math.Float64bits(expectedF64[i]) {
			return false
		}
	}

	for i := 0; i < 12; i++ {
		v, ok := d.ReadFloat64()
		if !ok || math.Float64bits(v) != math.Float64bits(orig.Covariance[i]) {
			return false
		}
	}

	rc, ok := d.ReadUint32()
	if !ok || int(rc) != orig.RangesCount {
		return false
	}
	for i := 0; i < orig.RangesCount; i++ {
		v, ok := d.ReadFloat32()
		if !ok || math.Float32bits(v) != math.Float32bits(orig.Ranges[i]) {
			return false
		}
	}

	tc, ok := d.ReadUint32()
	if !ok || int(tc) != orig.TagsCount {
		return false
	}
	for i := 0; i < orig.TagsCount; i++ {
		n, ok = d.ReadString(strBuf[:])
		if !ok || !bytesEqualStr(strBuf[:n], orig.Tags[i]) {
			return false
		}
	}

	return d.pos == len(d.buf)
}
