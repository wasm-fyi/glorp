package main

var gEngine RbacEngine

func fnv1a64U64(h, v uint64) uint64 {
	for s := uint(0); s < 64; s += 8 {
		h ^= (v >> s) & 0xFF
		h *= 1099511628211
	}
	return h
}

//go:wasmexport benchmark
func benchmark() uint64 {
	if !verifyRbacKAT(&gEngine) {
		return 0xDEAD0001
	}

	buildEnterprisePolicy(&gEngine)
	if gEngine.HasCycle || gEngine.TopoCount != gEngine.NumRoles {
		return 0xDEAD0002
	}

	var h uint64 = 14695981039346656037
	h = fnv1a64U64(h, uint64(gEngine.NumRoles))
	h = fnv1a64U64(h, uint64(gEngine.TopoCount))

	for i := uint16(0); i < gEngine.TopoCount; i++ {
		rid := gEngine.TopoOrder[i]
		r := &gEngine.Roles[rid]
		h = fnv1a64U64(h, uint64(rid))
		h = fnv1a64U64(h, r.EffectiveAllow.Lo)
		h = fnv1a64U64(h, r.EffectiveAllow.Hi)
		h = fnv1a64U64(h, r.EffectiveDeny.Lo)
		h = fnv1a64U64(h, uint64(r.EffectiveAllow.PopCount()))
	}

	var rng uint64 = 0x517cc1b727220a95
	var allowedCount uint64
	var deniedCount uint64
	var mfaBlockedCount uint64

	envs := [3]uint8{EnvDev, EnvStaging, EnvProd}
	// Evaluate 6,000 tenant-scoped authorization checks across all 512 principals.
	for i := 0; i < 6000; i++ {
		rng = rng*6364136223846793005 + 1442695040888963407
		pid := uint16(i % int(gEngine.NumPrincipals))
		tenantID := gEngine.Principals[pid].HomeTenant
		if (rng & 7) == 0 {
			tenantID = uint16((rng >> 20) % MaxTenants)
		}
		env := envs[(rng>>8)%3]
		resCat := uint16(1 << ((rng >> 12) & 7))
		req := PermBit(uint((rng >> 16) % 128))
		if (rng & 3) == 0 {
			req = req.Or(PermBit(uint((rng >> 24) % 128)))
		}

		dec := gEngine.Evaluate(pid, tenantID, env, resCat, req)
		if dec.Allowed {
			allowedCount++
		}
		if dec.DeniedByMask {
			deniedCount++
		}
		if dec.BlockedByMFA {
			mfaBlockedCount++
		}
		h = fnv1a64U64(h, dec.EffectiveMask.Lo^dec.EffectiveMask.Hi)
	}

	h = fnv1a64U64(h, allowedCount)
	h = fnv1a64U64(h, deniedCount)
	h = fnv1a64U64(h, mfaBlockedCount)
	return h
}

func main() {}
