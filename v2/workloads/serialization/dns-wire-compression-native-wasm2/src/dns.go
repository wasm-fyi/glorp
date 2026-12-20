package main

const (
	TypeA     uint16 = 1
	TypeNS    uint16 = 2
	TypeCNAME uint16 = 5
	TypeSOA   uint16 = 6
	TypePTR   uint16 = 12
	TypeMX    uint16 = 15
	TypeTXT   uint16 = 16
	TypeAAAA  uint16 = 28
	TypeSRV   uint16 = 33
	TypeOPT   uint16 = 41

	ClassIN uint16 = 1

	MaxQuestions = 8
	MaxRRs       = 48
	MaxWireBytes = 4096
	MaxNameLen   = 255
	MaxLabelLen  = 63
	MaxSuffixes  = 128
)

type DnsHeader struct {
	ID      uint16
	Flags   uint16
	QdCount uint16
	AnCount uint16
	NsCount uint16
	ArCount uint16
}

type DnsQuestion struct {
	Name   [MaxNameLen]byte
	NameN  int
	QType  uint16
	QClass uint16
}

type DnsRR struct {
	Name     [MaxNameLen]byte
	NameN    int
	Type     uint16
	Class    uint16
	TTL      uint32
	RDLength uint16

	// Parsed RDATA fields by record type
	IPv4    [4]byte
	IPv6    [16]byte
	Pref    uint16 // MX preference or SRV priority
	Weight  uint16 // SRV weight
	Port    uint16 // SRV port
	Target  [MaxNameLen]byte
	TargetN int
	MName   [MaxNameLen]byte
	MNameN  int
	RName   [MaxNameLen]byte
	RNameN  int
	Serial  uint32
	Refresh uint32
	Retry   uint32
	Expire  uint32
	MinTTL  uint32
	TxtData [256]byte
	TxtN    int
}

type DnsPacket struct {
	Header    DnsHeader
	Questions [MaxQuestions]DnsQuestion
	Answers   [MaxRRs]DnsRR
	Auth      [MaxRRs]DnsRR
	Addl      [MaxRRs]DnsRR
}

func (p *DnsPacket) Reset() {
	p.Header = DnsHeader{}
}

func copyNameFromStr(dst *[MaxNameLen]byte, s string) int {
	n := len(s)
	if n > MaxNameLen {
		n = MaxNameLen
	}
	for i := 0; i < n; i++ {
		dst[i] = s[i]
	}
	return n
}

func asciiLower(b byte) byte {
	if b >= 'A' && b <= 'Z' {
		return b + ('a' - 'A')
	}
	return b
}

func namesEqualCI(a []byte, b []byte) bool {
	if len(a) != len(b) {
		return false
	}
	for i := 0; i < len(a); i++ {
		if asciiLower(a[i]) != asciiLower(b[i]) {
			return false
		}
	}
	return true
}

func rrsEqual(a, b *DnsRR) bool {
	if !namesEqualCI(a.Name[:a.NameN], b.Name[:b.NameN]) {
		return false
	}
	if a.Type != b.Type || a.Class != b.Class || a.TTL != b.TTL {
		return false
	}
	switch a.Type {
	case TypeA:
		return a.IPv4 == b.IPv4
	case TypeAAAA:
		return a.IPv6 == b.IPv6
	case TypeNS, TypeCNAME, TypePTR:
		return namesEqualCI(a.Target[:a.TargetN], b.Target[:b.TargetN])
	case TypeMX:
		return a.Pref == b.Pref && namesEqualCI(a.Target[:a.TargetN], b.Target[:b.TargetN])
	case TypeSRV:
		return a.Pref == b.Pref && a.Weight == b.Weight && a.Port == b.Port &&
			namesEqualCI(a.Target[:a.TargetN], b.Target[:b.TargetN])
	case TypeSOA:
		return namesEqualCI(a.MName[:a.MNameN], b.MName[:b.MNameN]) &&
			namesEqualCI(a.RName[:a.RNameN], b.RName[:b.RNameN]) &&
			a.Serial == b.Serial && a.Refresh == b.Refresh &&
			a.Retry == b.Retry && a.Expire == b.Expire && a.MinTTL == b.MinTTL
	case TypeTXT, TypeOPT:
		if a.TxtN != b.TxtN {
			return false
		}
		for i := 0; i < a.TxtN; i++ {
			if a.TxtData[i] != b.TxtData[i] {
				return false
			}
		}
		return true
	}
	return false
}
