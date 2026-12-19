package main

// Permission bit indices across 128 cloud/edge capabilities.
const (
	PermIAMRead       = 0
	PermIAMWrite      = 1
	PermIAMAdmin      = 2
	PermIAMRotateKeys = 3

	PermComputeRead   = 16
	PermComputeDeploy = 17
	PermComputeScale  = 18
	PermComputeDelete = 19

	PermNetRead    = 32
	PermNetRoute   = 33
	PermNetFirewall = 34
	PermNetBGP     = 35

	PermDNSRead   = 48
	PermDNSRecord = 49
	PermDNSSEC    = 50

	PermKVRead   = 64
	PermKVWrite  = 65
	PermKVPurge  = 66

	PermBillingRead  = 80
	PermBillingWrite = 81
	PermBillingTax   = 82

	PermAuditRead   = 96
	PermAuditExport = 97
	PermKMSDecrypt  = 112
	PermKMSSign     = 113
	PermKMSRotate   = 114
	PermSecBreakGlass = 126
	PermRootSuper   = 127
)

const (
	ResIAM     uint16 = 1 << 0
	ResCompute uint16 = 1 << 1
	ResNetwork uint16 = 1 << 2
	ResDNS     uint16 = 1 << 3
	ResKV      uint16 = 1 << 4
	ResBilling uint16 = 1 << 5
	ResAudit   uint16 = 1 << 6
	ResKMS     uint16 = 1 << 7
	ResAll     uint16 = 0xFFFF
)

func maskRange(loBit, hiBit uint) PermMask {
	var m PermMask
	for b := loBit; b <= hiBit; b++ {
		m = m.Or(PermBit(b))
	}
	return m
}

func buildEnterprisePolicy(e *RbacEngine) {
	e.Reset()

	// Tier 0: Base leaf roles (0..7)
	rViewer := e.AddRole(
		PermBit(PermIAMRead).Or(PermBit(PermComputeRead)).Or(PermBit(PermNetRead)).Or(PermBit(PermDNSRead)).Or(PermBit(PermKVRead)),
		PermMask{}, EnvAll, false,
	)
	rAuditReader := e.AddRole(PermBit(PermAuditRead), PermMask{}, EnvAll, false)
	rBillingReader := e.AddRole(PermBit(PermBillingRead), PermMask{}, EnvAll, false)
	rKMSUser := e.AddRole(PermBit(PermKMSDecrypt).Or(PermBit(PermKMSSign)), PermMask{}, EnvAll, true)
	rRestrictedDeny := e.AddRole(PermMask{}, PermBit(PermComputeDelete).Or(PermBit(PermNetBGP)).Or(PermBit(PermKMSRotate)), EnvAll, false)

	// Tier 1: Domain practitioner roles (5..15)
	rComputeDev := e.AddRole(PermBit(PermComputeDeploy).Or(PermBit(PermComputeScale)), PermMask{}, EnvDev|EnvStaging, false)
	rNetOp := e.AddRole(PermBit(PermNetRoute).Or(PermBit(PermNetFirewall)), PermMask{}, EnvAll, false)
	rDNSOp := e.AddRole(PermBit(PermDNSRecord).Or(PermBit(PermDNSSEC)), PermMask{}, EnvAll, true)
	rKVDev := e.AddRole(PermBit(PermKVWrite), PermMask{}, EnvAll, false)
	rBillingAdmin := e.AddRole(PermBit(PermBillingWrite).Or(PermBit(PermBillingTax)), PermMask{}, EnvProd, true)
	rIAMOp := e.AddRole(PermBit(PermIAMWrite).Or(PermBit(PermIAMRotateKeys)), PermMask{}, EnvAll, true)
	rSecAuditor := e.AddRole(PermBit(PermAuditExport), PermMask{}, EnvAll, true)

	e.AddInheritance(rViewer, rComputeDev)
	e.AddInheritance(rViewer, rNetOp)
	e.AddInheritance(rViewer, rDNSOp)
	e.AddInheritance(rViewer, rKVDev)
	e.AddInheritance(rBillingReader, rBillingAdmin)
	e.AddInheritance(rViewer, rIAMOp)
	e.AddInheritance(rAuditReader, rSecAuditor)

	// Tier 2: Composite team roles with diamond inheritance (12..19)
	rProdDeployer := e.AddRole(PermBit(PermComputeDeploy).Or(PermBit(PermComputeScale)), PermMask{}, EnvProd, true)
	e.AddInheritance(rComputeDev, rProdDeployer)
	e.AddInheritance(rKVDev, rProdDeployer)

	rEdgeSRE := e.AddRole(PermBit(PermComputeDelete).Or(PermBit(PermNetBGP)).Or(PermBit(PermKVPurge)), PermMask{}, EnvAll, true)
	e.AddInheritance(rProdDeployer, rEdgeSRE)
	e.AddInheritance(rNetOp, rEdgeSRE)
	e.AddInheritance(rDNSOp, rEdgeSRE)

	rSecEngineer := e.AddRole(PermBit(PermKMSRotate).Or(PermBit(PermIAMAdmin)), PermMask{}, EnvAll, true)
	e.AddInheritance(rIAMOp, rSecEngineer)
	e.AddInheritance(rSecAuditor, rSecEngineer)
	e.AddInheritance(rKMSUser, rSecEngineer)

	// Guarded contractor role inherits compute/kv but also inherits explicit deny
	rContractor := e.AddRole(PermBit(PermKVPurge), PermMask{}, EnvDev|EnvStaging, false)
	e.AddInheritance(rComputeDev, rContractor)
	e.AddInheritance(rKVDev, rContractor)
	e.AddInheritance(rRestrictedDeny, rContractor)

	// Tier 3: Platform Admin & Org Owner
	rPlatformAdmin := e.AddRole(maskRange(0, 63), PermMask{}, EnvAll, true)
	e.AddInheritance(rEdgeSRE, rPlatformAdmin)
	e.AddInheritance(rSecEngineer, rPlatformAdmin)

	rOrgOwner := e.AddRole(PermBit(PermSecBreakGlass).Or(PermBit(PermRootSuper)), PermMask{}, EnvAll, true)
	e.AddInheritance(rPlatformAdmin, rOrgOwner)
	e.AddInheritance(rBillingAdmin, rOrgOwner)

	// Tier 4: 44 additional service-scoped micro-roles (18..61) for rich 62-role DAG
	for i := 0; i < 44; i++ {
		bit := uint(i % 120)
		m := PermBit(bit).Or(PermBit((bit + 17) % 120))
		deny := PermMask{}
		if i%9 == 0 {
			deny = PermBit(PermComputeDelete)
		}
		rid := e.AddRole(m, deny, EnvAll, (i%5) == 0)
		parentA := uint16(i % 12)
		parentB := uint16((i*3 + 1) % 16)
		e.AddInheritance(parentA, rid)
		if parentB != parentA {
			e.AddInheritance(parentB, rid)
		}
	}

	e.ResolveDAG()

	// Populate 512 principals with deterministic multi-tenant bindings
	var rng uint64 = 0x9e3779b97f4a7c15
	for p := uint16(0); p < MaxPrincipals; p++ {
		rng = rng*6364136223846793005 + 1442695040888963407
		homeTenant := uint16((rng >> 16) % MaxTenants)
		mfa := (rng & 7) != 0 // ~87.5% have MFA
		pid := e.AddPrincipal(homeTenant, mfa)

		nb := 1 + int((rng>>32)%4)
		for b := 0; b < nb; b++ {
			rng = rng*6364136223846793005 + 1442695040888963407
			roleID := uint16((rng >> 8) % uint64(e.NumRoles))
			ten := homeTenant
			if (rng & 31) == 0 {
				ten = GlobalTenant
			} else if (rng & 7) == 1 {
				ten = uint16((rng >> 24) % MaxTenants)
			}
			env := EnvAll
			if (rng & 3) == 0 {
				env = EnvDev | EnvStaging
			}
			scope := ResAll
			if (rng & 1) == 1 {
				scope = uint16(1<<((rng>>40)&7)) | uint16(1<<((rng>>44)&7))
			}
			e.BindRole(pid, roleID, ten, env, scope)
		}
	}
}

func verifyRbacKAT(testEng *RbacEngine) bool {
	// 1. Cycle detection test
	testEng.Reset()
	a := testEng.AddRole(PermBit(0), PermMask{}, EnvAll, false)
	b := testEng.AddRole(PermBit(1), PermMask{}, EnvAll, false)
	c := testEng.AddRole(PermBit(2), PermMask{}, EnvAll, false)
	testEng.AddInheritance(a, b)
	testEng.AddInheritance(b, c)
	testEng.AddInheritance(c, a)
	if testEng.ResolveDAG() || !testEng.HasCycle {
		return false
	}

	// 2. Diamond inheritance + explicit deny override + MFA gating + tenant isolation
	testEng.Reset()
	rBase := testEng.AddRole(PermBit(PermComputeRead), PermMask{}, EnvAll, false)
	rAllowDel := testEng.AddRole(PermBit(PermComputeDelete), PermMask{}, EnvAll, false)
	rDenyDel := testEng.AddRole(PermMask{}, PermBit(PermComputeDelete), EnvAll, false)
	rChild := testEng.AddRole(PermBit(PermKVRead), PermMask{}, EnvAll, true)
	testEng.AddInheritance(rBase, rAllowDel)
	testEng.AddInheritance(rBase, rDenyDel)
	testEng.AddInheritance(rAllowDel, rChild)
	testEng.AddInheritance(rDenyDel, rChild)
	if !testEng.ResolveDAG() || testEng.HasCycle {
		return false
	}

	pNoMFA := testEng.AddPrincipal(1, false)
	testEng.BindRole(pNoMFA, rChild, 1, EnvAll, ResAll)
	dec1 := testEng.Evaluate(pNoMFA, 1, EnvProd, ResCompute, PermBit(PermComputeRead))
	if dec1.Allowed || !dec1.BlockedByMFA {
		return false
	}

	pWithMFA := testEng.AddPrincipal(1, true)
	testEng.BindRole(pWithMFA, rChild, 1, EnvAll, ResAll)
	// Allowed: inherited PermComputeRead + direct PermKVRead
	dec2 := testEng.Evaluate(pWithMFA, 1, EnvProd, ResCompute, PermBit(PermComputeRead).Or(PermBit(PermKVRead)))
	if !dec2.Allowed {
		return false
	}
	// Denied: explicit deny overrides allow in diamond
	dec3 := testEng.Evaluate(pWithMFA, 1, EnvProd, ResCompute, PermBit(PermComputeDelete))
	if dec3.Allowed || !dec3.DeniedByMask {
		return false
	}
	// Tenant isolation: tenant 2 must fail
	dec4 := testEng.Evaluate(pWithMFA, 2, EnvProd, ResCompute, PermBit(PermComputeRead))
	if dec4.Allowed {
		return false
	}

	return true
}
