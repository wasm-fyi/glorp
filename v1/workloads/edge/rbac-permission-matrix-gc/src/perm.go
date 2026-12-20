package main

import "math/bits"

// PermMask is a 128-bit permission bitmask supporting 128 fine-grained actions.
type PermMask struct {
	Lo uint64
	Hi uint64
}

func PermBit(bit uint) PermMask {
	if bit < 64 {
		return PermMask{Lo: uint64(1) << bit}
	}
	if bit < 128 {
		return PermMask{Hi: uint64(1) << (bit - 64)}
	}
	return PermMask{}
}

func (a PermMask) Or(b PermMask) PermMask {
	return PermMask{Lo: a.Lo | b.Lo, Hi: a.Hi | b.Hi}
}

func (a PermMask) And(b PermMask) PermMask {
	return PermMask{Lo: a.Lo & b.Lo, Hi: a.Hi & b.Hi}
}

func (a PermMask) AndNot(b PermMask) PermMask {
	return PermMask{Lo: a.Lo &^ b.Lo, Hi: a.Hi &^ b.Hi}
}

func (a PermMask) HasAll(req PermMask) bool {
	return (a.Lo&req.Lo) == req.Lo && (a.Hi&req.Hi) == req.Hi
}

func (a PermMask) IsZero() bool {
	return a.Lo == 0 && a.Hi == 0
}

func (a PermMask) PopCount() int {
	return bits.OnesCount64(a.Lo) + bits.OnesCount64(a.Hi)
}

const (
	MaxRoles       = 64
	MaxParents     = 8
	MaxChildren    = 32
	MaxPrincipals  = 512
	MaxBindings    = 6
	MaxTenants     = 32
	GlobalTenant   = uint16(0xFFFF)
	EnvDev         = uint8(1 << 0)
	EnvStaging     = uint8(1 << 1)
	EnvProd        = uint8(1 << 2)
	EnvAll         = EnvDev | EnvStaging | EnvProd
	FlagRequireMFA = uint8(1 << 0)
)

type Role struct {
	DirectAllow    PermMask
	DirectDeny     PermMask
	EffectiveAllow PermMask
	EffectiveDeny  PermMask
	Parents        [MaxParents]uint16
	NumParents     uint8
	Children       [MaxChildren]uint16
	NumChildren    uint8
	RequireMFA     bool
	MinEnvMask     uint8
	Level          uint8
}

type RoleBinding struct {
	RoleID   uint16
	TenantID uint16 // GlobalTenant or specific tenant 0..MaxTenants-1
	EnvMask  uint8
	ResScope uint16 // Bitmask of resource categories permitted by this binding
}

type Principal struct {
	Bindings    [MaxBindings]RoleBinding
	NumBindings uint8
	MFAVerified bool
	HomeTenant  uint16
}

type RbacEngine struct {
	Roles         [MaxRoles]Role
	NumRoles      uint16
	TopoOrder     [MaxRoles]uint16
	TopoCount     uint16
	Principals    [MaxPrincipals]Principal
	NumPrincipals uint16
	HasCycle      bool
}

func (e *RbacEngine) Reset() {
	e.NumRoles = 0
	e.TopoCount = 0
	e.NumPrincipals = 0
	e.HasCycle = false
}

func (e *RbacEngine) AddRole(allow, deny PermMask, envMask uint8, requireMFA bool) uint16 {
	if int(e.NumRoles) >= MaxRoles {
		return 0xFFFF
	}
	id := e.NumRoles
	e.NumRoles++
	e.Roles[id] = Role{
		DirectAllow: allow,
		DirectDeny:  deny,
		MinEnvMask:  envMask,
		RequireMFA:  requireMFA,
	}
	return id
}

// AddInheritance adds edge parent -> child (child inherits permissions from parent).
func (e *RbacEngine) AddInheritance(parentID, childID uint16) bool {
	if parentID >= e.NumRoles || childID >= e.NumRoles || parentID == childID {
		return false
	}
	p := &e.Roles[parentID]
	c := &e.Roles[childID]
	for i := uint8(0); i < c.NumParents; i++ {
		if c.Parents[i] == parentID {
			return true
		}
	}
	if int(c.NumParents) >= MaxParents || int(p.NumChildren) >= MaxChildren {
		return false
	}
	c.Parents[c.NumParents] = parentID
	c.NumParents++
	p.Children[p.NumChildren] = childID
	p.NumChildren++
	return true
}

// ResolveDAG topologically sorts the role DAG using Kahn's algorithm and
// propagates inherited Allow and Deny 128-bit permission masks.
func (e *RbacEngine) ResolveDAG() bool {
	var inDegree [MaxRoles]uint8
	var queue [MaxRoles]uint16
	var qHead, qTail uint16

	for i := uint16(0); i < e.NumRoles; i++ {
		inDegree[i] = e.Roles[i].NumParents
		e.Roles[i].EffectiveAllow = e.Roles[i].DirectAllow
		e.Roles[i].EffectiveDeny = e.Roles[i].DirectDeny
		e.Roles[i].Level = 0
		if inDegree[i] == 0 {
			queue[qTail] = i
			qTail++
		}
	}

	e.TopoCount = 0
	for qHead < qTail {
		u := queue[qHead]
		qHead++
		e.TopoOrder[e.TopoCount] = u
		e.TopoCount++

		ur := &e.Roles[u]
		// Compute effective mask for u after all parents have completed.
		ur.EffectiveAllow = ur.EffectiveAllow.AndNot(ur.EffectiveDeny)

		for i := uint8(0); i < ur.NumChildren; i++ {
			v := ur.Children[i]
			vr := &e.Roles[v]
			vr.EffectiveAllow = vr.EffectiveAllow.Or(ur.EffectiveAllow)
			vr.EffectiveDeny = vr.EffectiveDeny.Or(ur.EffectiveDeny)
			if ur.RequireMFA {
				vr.RequireMFA = true
			}
			if ur.Level+1 > vr.Level {
				vr.Level = ur.Level + 1
			}
			inDegree[v]--
			if inDegree[v] == 0 {
				queue[qTail] = v
				qTail++
			}
		}
	}

	e.HasCycle = e.TopoCount != e.NumRoles
	return !e.HasCycle
}

func (e *RbacEngine) AddPrincipal(homeTenant uint16, mfaVerified bool) uint16 {
	if int(e.NumPrincipals) >= MaxPrincipals {
		return 0xFFFF
	}
	id := e.NumPrincipals
	e.NumPrincipals++
	e.Principals[id] = Principal{
		HomeTenant:  homeTenant,
		MFAVerified: mfaVerified,
	}
	return id
}

func (e *RbacEngine) BindRole(principalID, roleID, tenantID uint16, envMask uint8, resScope uint16) bool {
	if principalID >= e.NumPrincipals || roleID >= e.NumRoles {
		return false
	}
	p := &e.Principals[principalID]
	if int(p.NumBindings) >= MaxBindings {
		return false
	}
	p.Bindings[p.NumBindings] = RoleBinding{
		RoleID:   roleID,
		TenantID: tenantID,
		EnvMask:  envMask,
		ResScope: resScope,
	}
	p.NumBindings++
	return true
}

type EvalDecision struct {
	Allowed       bool
	EffectiveMask PermMask
	MatchedRoles  uint8
	DeniedByMask  bool
	BlockedByMFA  bool
}

// Evaluate checks whether principalID can perform `required` permissions on
// `(tenantID, envBit, resCategory)` by combining all matching role bindings and
// enforcing explicit-deny precedence.
func (e *RbacEngine) Evaluate(principalID, tenantID uint16, envBit uint8, resCategory uint16, required PermMask) EvalDecision {
	var dec EvalDecision
	if principalID >= e.NumPrincipals || e.HasCycle {
		return dec
	}
	p := &e.Principals[principalID]
	var combinedAllow PermMask
	var combinedDeny PermMask

	for i := uint8(0); i < p.NumBindings; i++ {
		b := p.Bindings[i]
		if b.TenantID != GlobalTenant && b.TenantID != tenantID {
			continue
		}
		if (b.EnvMask & envBit) == 0 {
			continue
		}
		if (b.ResScope & resCategory) == 0 {
			continue
		}
		r := &e.Roles[b.RoleID]
		if (r.MinEnvMask & envBit) == 0 {
			continue
		}
		if r.RequireMFA && !p.MFAVerified {
			dec.BlockedByMFA = true
			continue
		}
		dec.MatchedRoles++
		combinedAllow = combinedAllow.Or(r.EffectiveAllow)
		combinedDeny = combinedDeny.Or(r.EffectiveDeny)
	}

	effective := combinedAllow.AndNot(combinedDeny)
	dec.EffectiveMask = effective
	if !combinedDeny.And(required).IsZero() {
		dec.DeniedByMask = true
		dec.Allowed = false
		return dec
	}
	dec.Allowed = effective.HasAll(required)
	return dec
}
