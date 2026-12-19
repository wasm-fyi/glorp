package main

type Ability uint8

const (
	AbilityCopy  Ability = 1 << 0
	AbilityDrop  Ability = 1 << 1
	AbilityStore Ability = 1 << 2
	AbilityKey   Ability = 1 << 3
)

type TypeKind uint8

const (
	KindInvalid TypeKind = iota
	KindU64
	KindBool
	KindAddress
	KindSigner
	KindStruct
	KindImmRef
	KindMutRef
)

type TypeTag struct {
	Kind     TypeKind
	ModuleID uint16
	StructID uint16
	Inner    *TypeTag
}

func TypeU64() TypeTag     { return TypeTag{Kind: KindU64} }
func TypeBool() TypeTag    { return TypeTag{Kind: KindBool} }
func TypeAddress() TypeTag { return TypeTag{Kind: KindAddress} }
func TypeSigner() TypeTag  { return TypeTag{Kind: KindSigner} }

func TypeStruct(modID, structID uint16) TypeTag {
	return TypeTag{Kind: KindStruct, ModuleID: modID, StructID: structID}
}

func TypeImmRef(inner TypeTag) TypeTag {
	return TypeTag{Kind: KindImmRef, Inner: &inner}
}

func TypeMutRef(inner TypeTag) TypeTag {
	return TypeTag{Kind: KindMutRef, Inner: &inner}
}

func (t TypeTag) Equals(other TypeTag) bool {
	if t.Kind != other.Kind {
		return false
	}
	switch t.Kind {
	case KindStruct:
		return t.ModuleID == other.ModuleID && t.StructID == other.StructID
	case KindImmRef, KindMutRef:
		if t.Inner == nil || other.Inner == nil {
			return t.Inner == other.Inner
		}
		return t.Inner.Equals(*other.Inner)
	default:
		return true
	}
}

func (t TypeTag) IsRef() bool {
	return t.Kind == KindImmRef || t.Kind == KindMutRef
}

type StructDef struct {
	ID        uint16
	Name      string
	Abilities Ability
	Fields    []TypeTag
}

type ModuleDef struct {
	ID      uint16
	Address uint64
	Name    string
	Structs []StructDef
	Funcs   []FunctionDef
}

type ModuleRegistry struct {
	Modules map[uint16]*ModuleDef
}

func NewModuleRegistry() *ModuleRegistry {
	return &ModuleRegistry{
		Modules: make(map[uint16]*ModuleDef),
	}
}

func (r *ModuleRegistry) Register(m *ModuleDef) {
	r.Modules[m.ID] = m
}

func (r *ModuleRegistry) GetStruct(modID, structID uint16) (*StructDef, bool) {
	m, ok := r.Modules[modID]
	if !ok || int(structID) >= len(m.Structs) {
		return nil, false
	}
	return &m.Structs[structID], true
}

func (r *ModuleRegistry) GetFunc(modID, funcID uint16) (*FunctionDef, bool) {
	m, ok := r.Modules[modID]
	if !ok || int(funcID) >= len(m.Funcs) {
		return nil, false
	}
	return &m.Funcs[funcID], true
}

func (r *ModuleRegistry) AbilitiesOf(t TypeTag) Ability {
	switch t.Kind {
	case KindU64, KindBool, KindAddress:
		return AbilityCopy | AbilityDrop | AbilityStore
	case KindSigner:
		return AbilityDrop
	case KindImmRef, KindMutRef:
		return AbilityCopy | AbilityDrop
	case KindStruct:
		sd, ok := r.GetStruct(t.ModuleID, t.StructID)
		if !ok {
			return 0
		}
		return sd.Abilities
	default:
		return 0
	}
}

func (r *ModuleRegistry) HasAbility(t TypeTag, ab Ability) bool {
	return (r.AbilitiesOf(t) & ab) == ab
}
