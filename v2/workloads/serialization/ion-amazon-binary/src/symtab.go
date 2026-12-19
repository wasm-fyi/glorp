package main

const (
	SidIon                 = 1
	SidIon10               = 2
	SidIonSymbolTable      = 3
	SidName                = 4
	SidVersion             = 5
	SidImports             = 6
	SidSymbols             = 7
	SidMaxID               = 8
	SidIonSharedSymbolTbl  = 9
	SystemMaxID            = 9
	MaxSymbols             = 256
)

var systemSymbols = [10]string{
	"",
	"$ion",
	"$ion_1_0",
	"$ion_symbol_table",
	"name",
	"version",
	"imports",
	"symbols",
	"max_id",
	"$ion_shared_symbol_table",
}

type SharedTableCatalogEntry struct {
	Name    string
	Version int32
	Symbols []string
}

var sharedCatalog = [2]SharedTableCatalogEntry{
	{
		Name:    "acme.telemetry",
		Version: 1,
		Symbols: []string{
			"service", "region", "latency_ms", "status_code",
			"tenant_id", "trace_id", "payload_bytes", "cpu_pct",
			"ok", "degraded", "timeout", "region_eu",
		},
	},
	{
		Name:    "acme.ledger",
		Version: 2,
		Symbols: []string{
			"account_id", "currency", "amount", "fee",
			"settled_at", "tx_hash", "USD", "EUR",
			"JPY", "BTC",
		},
	},
}

type ImportSpec struct {
	Name    string
	Version int32
	MaxID   int32
}

type SymbolTable struct {
	Syms     [MaxSymbols]string
	Count    int // 1-based max SID currently assigned (starts at 9)
	Imports  [4]ImportSpec
	NumImp   int
	LocalIdx int // SID where local symbols begin
}

func (st *SymbolTable) ResetToSystem() {
	for i := 1; i <= SystemMaxID; i++ {
		st.Syms[i] = systemSymbols[i]
	}
	st.Count = SystemMaxID
	st.NumImp = 0
	st.LocalIdx = SystemMaxID + 1
}

func findSharedTable(name string, version int32) *SharedTableCatalogEntry {
	for i := 0; i < len(sharedCatalog); i++ {
		if sharedCatalog[i].Name == name && sharedCatalog[i].Version == version {
			return &sharedCatalog[i]
		}
	}
	return nil
}

func (st *SymbolTable) AddImport(name string, version int32, maxID int32) {
	if st.NumImp < len(st.Imports) {
		st.Imports[st.NumImp] = ImportSpec{Name: name, Version: version, MaxID: maxID}
		st.NumImp++
	}
	cat := findSharedTable(name, version)
	for i := int32(0); i < maxID; i++ {
		if st.Count+1 >= MaxSymbols {
			break
		}
		st.Count++
		if cat != nil && int(i) < len(cat.Symbols) {
			st.Syms[st.Count] = cat.Symbols[i]
		} else {
			st.Syms[st.Count] = ""
		}
	}
	st.LocalIdx = st.Count + 1
}

func (st *SymbolTable) AddLocalSymbol(s string) uint32 {
	if st.Count+1 >= MaxSymbols {
		return 0
	}
	st.Count++
	st.Syms[st.Count] = s
	return uint32(st.Count)
}

func (st *SymbolTable) Intern(s string) (uint32, bool) {
	for i := 1; i <= st.Count; i++ {
		if st.Syms[i] == s {
			return uint32(i), false
		}
	}
	sid := st.AddLocalSymbol(s)
	return sid, true
}

func (st *SymbolTable) Lookup(sid uint32) (string, bool) {
	if sid == 0 || int(sid) > st.Count {
		return "", false
	}
	return st.Syms[sid], true
}
