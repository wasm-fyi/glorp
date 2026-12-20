package main

const NumRows = 16384

type FactRow struct {
	TenantID  uint16
	RegionID  uint8
	ServiceID uint8
	Status    uint16
	LatencyUs int64
	BytesSent int64
}

func xorshift32(s *uint32) uint32 {
	x := *s
	x ^= x << 13
	x ^= x >> 17
	x ^= x << 5
	*s = x
	return x
}

func generateFacts(rows *[NumRows]FactRow) {
	rng := uint32(0x9E3779B9)
	for i := 0; i < NumRows; i++ {
		r1 := xorshift32(&rng)
		r2 := xorshift32(&rng)

		// Zipfian-like skew on tenant IDs: 40% hot tenants (0..7), 60% long tail (0..63)
		var tenant uint16
		if (r1 % 10) < 4 {
			tenant = uint16(r1 & 7)
		} else {
			tenant = uint16((r1 >> 3) & 63)
		}

		region := uint8((r1 >> 10) % 6)
		service := uint8((r1 >> 14) % 12)

		var status uint16
		if (r2 & 15) == 0 {
			status = 500 + uint16(r2&3)
		} else if (r2 & 7) == 1 {
			status = 400 + uint16((r2>>4)&3)
		} else {
			status = 200
		}

		// Realistic multi-modal latency (base per service + occasional tail spike)
		baseLat := int64(250 + int(service)*120 + int(region)*45)
		jitter := int64((r2 >> 8) & 511)
		if (r2 & 63) == 63 {
			jitter += 12000 // tail spike
		}
		bytes := int64(128 + int((r2>>17)&4095) + int(service)*64)

		rows[i] = FactRow{
			TenantID:  tenant,
			RegionID:  region,
			ServiceID: service,
			Status:    status,
			LatencyUs: baseLat + jitter,
			BytesSent: bytes,
		}
	}
}
