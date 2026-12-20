package main

import "hash/crc32"

var (
	gEncLEBuf [4096]byte
	gEncBEBuf [4096]byte
	gPlBuf    [1024]byte
	gEnc      CdrEncoder
	gDec      CdrDecoder
	gMsg      OdometryMsg
)

func splitmix64(state *uint64) uint64 {
	*state += 0x9e3779b97f4a7c15
	z := *state
	z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ^ (z >> 27)) * 0x94d049bb133111eb
	return z ^ (z >> 31)
}

func fnv1a64Bytes(h uint64, b []byte) uint64 {
	for i := 0; i < len(b); i++ {
		h ^= uint64(b[i])
		h *= 1099511628211
	}
	return h
}

func verifyCdrAlignmentKAT() bool {
	// Verify natural 1/2/4/8-byte alignment relative to payload origin=4:
	// Encap header (4B) + uint8(0xAA) [offset 4->5] + uint16(0x1234) [aligned to 6..7]
	// + uint8(0xBB) [8] + uint64(0x0102030405060708) [aligned to 12..19 (rel 8..15)]
	gEnc.Reset(gEncLEBuf[:], EncapCdrLE)
	gEnc.WriteUint8(0xAA)
	gEnc.WriteUint16(0x1234)
	gEnc.WriteUint8(0xBB)
	gEnc.WriteUint64(0x0102030405060708)
	got := gEnc.Bytes()
	want := [20]byte{
		0x00, 0x01, 0x00, 0x00, // CDR_LE header
		0xAA, 0x00,             // u8 + 1B pad for u16
		0x34, 0x12,             // u16 LE
		0xBB, 0x00, 0x00, 0x00, // u8 + 3B pad for u64 (rel offset 4 -> 8)
		0x08, 0x07, 0x06, 0x05, 0x04, 0x03, 0x02, 0x01,
	}
	if len(got) != len(want) {
		return false
	}
	for i := 0; i < len(want); i++ {
		if got[i] != want[i] {
			return false
		}
	}
	return true
}

func synthesizeOdom(msg *OdometryMsg, round int, rng *uint64) {
	frames := [4]string{"odom", "map", "base_link", "imu_link"}
	children := [4]string{"base_footprint", "lidar_top", "chassis", "wheel_odom"}
	tagPool := [6]string{"rtps", "nav2", "ekf", "imu", "slam", "qos_reliable"}

	msg.Header = RosHeader{
		Sec:     1734560000 + int32(round*3),
		Nanosec: uint32(splitmix64(rng) % 1000000000),
		FrameID: frames[round&3],
	}
	msg.ChildFrame = children[(round+1)&3]
	msg.SeqFlags = uint8(splitmix64(rng) & 0xFF)
	msg.Active = (round & 1) == 0
	msg.ChannelID = uint16(100 + round*11)

	msg.Pos = Vector3{
		X: float64(int32(splitmix64(rng)&0xFFFF)) * 0.01,
		Y: float64(int32(splitmix64(rng)&0xFFFF)) * 0.01,
		Z: float64(round) * 0.125,
	}
	msg.Ori = Quaternion{X: 0.0, Y: 0.0, Z: 0.7071067811865475, W: 0.7071067811865475}
	msg.LinearVel = Vector3{X: 1.25 + float64(round)*0.05, Y: -0.125, Z: 0.0}
	msg.AngularVel = Vector3{X: 0.0, Y: 0.0, Z: float64(round%7) * 0.25}

	for i := 0; i < 12; i++ {
		msg.Covariance[i] = float64(i+1) * 0.001
	}
	msg.RangesCount = 8 + (round % 17)
	for i := 0; i < msg.RangesCount; i++ {
		msg.Ranges[i] = float32(i+1) * 0.375
	}
	msg.TagsCount = 2 + (round % 5)
	for i := 0; i < msg.TagsCount; i++ {
		msg.Tags[i] = tagPool[(round+i)%6]
	}
}

func verifyPlCdrRoundTrip(round int) bool {
	gEnc.Reset(gPlBuf[:], EncapPlCdrLE)
	lo, vs := gEnc.BeginParam(0x0015)
	gEnc.WriteUint32(0x44445300 + uint32(round))
	gEnc.EndParam(lo, vs)
	lo, vs = gEnc.BeginParam(0x002C)
	gEnc.WriteString("/rt/odom")
	gEnc.EndParam(lo, vs)
	lo, vs = gEnc.BeginParam(0x0030)
	gEnc.WriteString("nav_msgs::msg::dds_::Odometry_")
	gEnc.EndParam(lo, vs)
	gEnc.WriteParamSentinel()
	wire := gEnc.Bytes()

	if !gDec.Init(wire) || gDec.encap != EncapPlCdrLE {
		return false
	}
	seenParams := 0
	for gDec.pos+4 <= len(gDec.buf) {
		pid, ok1 := gDec.ReadUint16()
		plen, ok2 := gDec.ReadUint16()
		if !ok1 || !ok2 {
			return false
		}
		if pid == 0x0001 {
			return seenParams == 3
		}
		if gDec.pos+int(plen) > len(gDec.buf) {
			return false
		}
		gDec.pos += int(plen)
		seenParams++
	}
	return false
}

//go:wasmexport benchmark
func benchmark() uint64 {
	if !verifyCdrAlignmentKAT() {
		return 0xDEAD0001
	}

	var checksum uint64 = 14695981039346656037
	var rng uint64 = 0x4344525F44445331

	for round := 0; round < 40; round++ {
		synthesizeOdom(&gMsg, round, &rng)

		// Encode in both CDR_LE and CDR_BE
		gEnc.Reset(gEncLEBuf[:], EncapCdrLE)
		gMsg.Encode(&gEnc)
		wireLE := gEnc.Bytes()

		gEnc.Reset(gEncBEBuf[:], EncapCdrBE)
		gMsg.Encode(&gEnc)
		wireBE := gEnc.Bytes()

		if len(wireLE) != len(wireBE) {
			return 0xDEAD0002
		}

		// Decode and field-verify both endian encodings
		if !gDec.Init(wireLE) || !DecodeAndVerifyOdometry(&gDec, &gMsg) {
			return 0xDEAD0003
		}
		if !gDec.Init(wireBE) || !DecodeAndVerifyOdometry(&gDec, &gMsg) {
			return 0xDEAD0004
		}

		if !verifyPlCdrRoundTrip(round) {
			return 0xDEAD0005
		}

		c1 := crc32.ChecksumIEEE(wireLE)
		c2 := crc32.ChecksumIEEE(wireBE)
		checksum = fnv1a64Bytes(checksum, wireLE)
		checksum = fnv1a64Bytes(checksum, wireBE)
		checksum ^= uint64(c1) | (uint64(c2) << 32)
		checksum *= 1099511628211
	}

	return checksum
}

func main() {}
