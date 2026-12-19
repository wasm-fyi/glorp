package main

import "encoding/binary"

const (
	CtInvalid uint32 = iota
	CtNew
	CtEstablished
	CtRelated
)

type Packet struct {
	Data    [64]byte
	Len     uint32
	Iif     uint32
	Mark    uint32
	CtState uint32
	Proto   uint16 // 0x0800 IPv4
	L4Off   uint8
}

func synthPacket(seed uint32) Packet {
	var p Packet
	s := uint64(seed)*0x9e3779b97f4a7c15 + 0x517cc1b727220a95
	next := func() uint32 {
		s += 0x9e3779b97f4a7c15
		z := (s ^ (s >> 30)) * 0xbf58476d1ce4e5b9
		z = (z ^ (z >> 27)) * 0x94d049bb133111eb
		return uint32(z ^ (z >> 31))
	}

	p.Proto = 0x0800
	p.L4Off = 20
	p.Iif = 1 + (next() % 4)
	p.Len = 64 + (next() % 1400)

	// IPv4 header at Data[0..20)
	p.Data[0] = 0x45
	binary.BigEndian.PutUint16(p.Data[2:4], uint16(p.Len))
	p.Data[8] = 64 // TTL

	var l4proto uint8 = 6 // TCP
	switch seed % 7 {
	case 5:
		l4proto = 17 // UDP
	case 6:
		l4proto = 1 // ICMP
	}
	p.Data[9] = l4proto

	// Source IP across 4 subnets (including blocked 203.0.113.x and private 10.0.x.x)
	var srcIP uint32
	switch seed % 5 {
	case 0:
		srcIP = 0x0A000100 | (next() & 0xFF) // 10.0.1.x
	case 1:
		srcIP = 0xCB007100 | (next() & 0x0F) // 203.0.113.0..15 (some blocked)
	case 2:
		srcIP = 0xC0A80100 | (next() & 0x3F) // 192.168.1.x
	default:
		srcIP = 0xAC100000 | (next() & 0xFF) // 172.16.0.x
	}
	dstIP := uint32(0x0A000001)
	binary.BigEndian.PutUint32(p.Data[12:16], srcIP)
	binary.BigEndian.PutUint32(p.Data[16:20], dstIP)

	// L4 header at Data[20..40)
	srcPort := uint16(1024 + (next() % 60000))
	ports := [6]uint16{22, 80, 443, 8080, 23, 3389}
	dstPort := ports[next()%6]
	binary.BigEndian.PutUint16(p.Data[20:22], srcPort)
	binary.BigEndian.PutUint16(p.Data[22:24], dstPort)
	if l4proto == 6 {
		flags := uint8(0x10) // ACK
		if seed%4 == 0 {
			flags = 0x02 // SYN
		}
		p.Data[33] = flags
	}

	switch seed % 6 {
	case 0:
		p.CtState = CtEstablished
	case 1:
		p.CtState = CtNew
	case 2:
		p.CtState = CtRelated
	case 3:
		p.CtState = CtNew
	case 4:
		p.CtState = CtEstablished
	default:
		p.CtState = CtInvalid
	}
	return p
}
