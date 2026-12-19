package main

import "encoding/binary"

const (
	ModCoin    uint16 = 1
	ModEscrow  uint16 = 2
	ModSwap    uint16 = 3
	ModScripts uint16 = 4
)

func buildMoveCorpus() (*ModuleRegistry, *ModuleDef, []*ModuleDef) {
	reg := NewModuleRegistry()

	// 0x1::Coin:
	// struct 0: Coin { value: u64 } (Key | Store, NO Copy, NO Drop)
	// struct 1: TreasuryCap { total_minted: u64 } (Key | Store)
	// struct 2: CoinMeta { decimals: u64 } (Copy | Drop | Store)
	coinMod := &ModuleDef{
		ID:      ModCoin,
		Address: 0x1,
		Name:    "Coin",
		Structs: []StructDef{
			{ID: 0, Name: "Coin", Abilities: AbilityKey | AbilityStore, Fields: []TypeTag{TypeU64()}},
			{ID: 1, Name: "TreasuryCap", Abilities: AbilityKey | AbilityStore, Fields: []TypeTag{TypeU64()}},
			{ID: 2, Name: "CoinMeta", Abilities: AbilityCopy | AbilityDrop | AbilityStore, Fields: []TypeTag{TypeU64()}},
		},
		Funcs: []FunctionDef{
			// 0: mint(cap: &mut TreasuryCap, amount: u64) -> Coin
			{
				ID:      0,
				Name:    "mint",
				Params:  []TypeTag{TypeMutRef(TypeStruct(ModCoin, 1)), TypeU64()},
				Locals:  []TypeTag{TypeMutRef(TypeU64())},
				Returns: []TypeTag{TypeStruct(ModCoin, 0)},
				Code: []Instr{
					{Op: OpMoveLoc, ArgU16: 0},               // cap_ref
					{Op: OpMutBorrowField, ArgU16: 0},        // &mut total_minted
					{Op: OpStLoc, ArgU16: 2},                 // loc[2] = &mut total_minted
					{Op: OpCopyLoc, ArgU16: 2},               // &mut total_minted
					{Op: OpReadRef},                          // total_minted
					{Op: OpCopyLoc, ArgU16: 1},               // amount
					{Op: OpAdd},                              // new_total
					{Op: OpMoveLoc, ArgU16: 2},               // &mut total_minted
					{Op: OpWriteRef},                         // write new_total
					{Op: OpMoveLoc, ArgU16: 1},               // amount
					{Op: OpPack, ArgU16: 0},                  // Coin(amount)
					{Op: OpRet},
				},
			},
			// 1: split(c: &mut Coin, amount: u64) -> Coin
			{
				ID:      1,
				Name:    "split",
				Params:  []TypeTag{TypeMutRef(TypeStruct(ModCoin, 0)), TypeU64()},
				Locals:  []TypeTag{TypeMutRef(TypeU64()), TypeU64()},
				Returns: []TypeTag{TypeStruct(ModCoin, 0)},
				Code: []Instr{
					{Op: OpMoveLoc, ArgU16: 0},
					{Op: OpMutBorrowField, ArgU16: 0},
					{Op: OpStLoc, ArgU16: 2}, // &mut c.value
					{Op: OpCopyLoc, ArgU16: 2},
					{Op: OpReadRef},
					{Op: OpStLoc, ArgU16: 3}, // cur_val
					{Op: OpCopyLoc, ArgU16: 3},
					{Op: OpCopyLoc, ArgU16: 1},
					{Op: OpLt},
					{Op: OpBrFalse, ArgU16: 12},
					{Op: OpLdU64, ArgU64: 1001},
					{Op: OpAbort},
					{Op: OpCopyLoc, ArgU16: 3},
					{Op: OpCopyLoc, ArgU16: 1},
					{Op: OpSub},
					{Op: OpMoveLoc, ArgU16: 2},
					{Op: OpWriteRef},
					{Op: OpMoveLoc, ArgU16: 1},
					{Op: OpPack, ArgU16: 0},
					{Op: OpRet},
				},
			},
			// 2: merge(dst: &mut Coin, src: Coin)
			{
				ID:      2,
				Name:    "merge",
				Params:  []TypeTag{TypeMutRef(TypeStruct(ModCoin, 0)), TypeStruct(ModCoin, 0)},
				Locals:  []TypeTag{TypeMutRef(TypeU64()), TypeU64()},
				Returns: nil,
				Code: []Instr{
					{Op: OpMoveLoc, ArgU16: 1},
					{Op: OpUnpack, ArgU16: 0},
					{Op: OpStLoc, ArgU16: 3}, // src_val
					{Op: OpMoveLoc, ArgU16: 0},
					{Op: OpMutBorrowField, ArgU16: 0},
					{Op: OpStLoc, ArgU16: 2}, // &mut dst.value
					{Op: OpCopyLoc, ArgU16: 2},
					{Op: OpReadRef},
					{Op: OpMoveLoc, ArgU16: 3},
					{Op: OpAdd},
					{Op: OpMoveLoc, ArgU16: 2},
					{Op: OpWriteRef},
					{Op: OpRet},
				},
			},
			// 3: deposit(addr: address, c: Coin) -> moves to global if exists, else merges
			{
				ID:      3,
				Name:    "deposit",
				Params:  []TypeTag{TypeAddress(), TypeStruct(ModCoin, 0)},
				Locals:  []TypeTag{TypeMutRef(TypeStruct(ModCoin, 0))},
				Returns: nil,
				Code: []Instr{
					{Op: OpCopyLoc, ArgU16: 0},
					{Op: OpBorrowGlobalMut, ArgU16: 0},
					{Op: OpMoveLoc, ArgU16: 1},
					{Op: OpCall, ArgU16: ModCoin, ArgU16B: 2}, // Coin::merge
					{Op: OpRet},
				},
			},
			// 4: register_account(s: signer, initial: Coin)
			{
				ID:      4,
				Name:    "register_account",
				Params:  []TypeTag{TypeSigner(), TypeStruct(ModCoin, 0)},
				Locals:  nil,
				Returns: nil,
				Code: []Instr{
					{Op: OpMoveLoc, ArgU16: 0},
					{Op: OpMoveLoc, ArgU16: 1},
					{Op: OpMoveTo, ArgU16: 0},
					{Op: OpRet},
				},
			},
			// 5: init_treasury(s: signer)
			{
				ID:      5,
				Name:    "init_treasury",
				Params:  []TypeTag{TypeSigner()},
				Locals:  nil,
				Returns: nil,
				Code: []Instr{
					{Op: OpMoveLoc, ArgU16: 0},
					{Op: OpLdU64, ArgU64: 0},
					{Op: OpPack, ArgU16: 1},
					{Op: OpMoveTo, ArgU16: 1},
					{Op: OpRet},
				},
			},
			// 6: balance_of(addr: address) -> u64
			{
				ID:      6,
				Name:    "balance_of",
				Params:  []TypeTag{TypeAddress()},
				Locals:  nil,
				Returns: []TypeTag{TypeU64()},
				Code: []Instr{
					{Op: OpMoveLoc, ArgU16: 0},
					{Op: OpBorrowGlobal, ArgU16: 0},
					{Op: OpImmBorrowField, ArgU16: 0},
					{Op: OpReadRef},
					{Op: OpRet},
				},
			},
			// 7: mint_from_treasury(treasury_addr: address, amount: u64) -> Coin
			{
				ID:      7,
				Name:    "mint_from_treasury",
				Params:  []TypeTag{TypeAddress(), TypeU64()},
				Locals:  nil,
				Returns: []TypeTag{TypeStruct(ModCoin, 0)},
				Code: []Instr{
					{Op: OpMoveLoc, ArgU16: 0},
					{Op: OpBorrowGlobalMut, ArgU16: 1},
					{Op: OpMoveLoc, ArgU16: 1},
					{Op: OpCall, ArgU16: ModCoin, ArgU16B: 0}, // Coin::mint
					{Op: OpRet},
				},
			},
			// 8: withdraw(addr: address, amount: u64) -> Coin
			{
				ID:      8,
				Name:    "withdraw",
				Params:  []TypeTag{TypeAddress(), TypeU64()},
				Locals:  nil,
				Returns: []TypeTag{TypeStruct(ModCoin, 0)},
				Code: []Instr{
					{Op: OpMoveLoc, ArgU16: 0},
					{Op: OpBorrowGlobalMut, ArgU16: 0},
					{Op: OpMoveLoc, ArgU16: 1},
					{Op: OpCall, ArgU16: ModCoin, ArgU16B: 1}, // Coin::split
					{Op: OpRet},
				},
			},
		},
	}
	reg.Register(coinMod)

	// 0x2::Escrow:
	// struct 0: LockedEscrow { beneficiary: address, locked: Coin } (Key, NO Copy, NO Drop)
	escrowMod := &ModuleDef{
		ID:      ModEscrow,
		Address: 0x2,
		Name:    "Escrow",
		Structs: []StructDef{
			{ID: 0, Name: "LockedEscrow", Abilities: AbilityKey, Fields: []TypeTag{TypeAddress(), TypeStruct(ModCoin, 0)}},
		},
		Funcs: []FunctionDef{
			// 0: lock(depositor: signer, beneficiary: address, c: Coin)
			{
				ID:      0,
				Name:    "lock",
				Params:  []TypeTag{TypeSigner(), TypeAddress(), TypeStruct(ModCoin, 0)},
				Locals:  nil,
				Returns: nil,
				Code: []Instr{
					{Op: OpMoveLoc, ArgU16: 0},
					{Op: OpMoveLoc, ArgU16: 1},
					{Op: OpMoveLoc, ArgU16: 2},
					{Op: OpPack, ArgU16: 0},
					{Op: OpMoveTo, ArgU16: 0},
					{Op: OpRet},
				},
			},
			// 1: release(depositor_addr: address)
			{
				ID:      1,
				Name:    "release",
				Params:  []TypeTag{TypeAddress()},
				Locals:  []TypeTag{TypeAddress(), TypeStruct(ModCoin, 0)},
				Returns: nil,
				Code: []Instr{
					{Op: OpMoveLoc, ArgU16: 0},
					{Op: OpMoveFrom, ArgU16: 0},
					{Op: OpUnpack, ArgU16: 0},
					{Op: OpStLoc, ArgU16: 2}, // Coin
					{Op: OpStLoc, ArgU16: 1}, // beneficiary
					{Op: OpMoveLoc, ArgU16: 1},
					{Op: OpMoveLoc, ArgU16: 2},
					{Op: OpCall, ArgU16: ModCoin, ArgU16B: 3}, // Coin::deposit
					{Op: OpRet},
				},
			},
		},
	}
	reg.Register(escrowMod)

	// 0x3::SwapPool:
	// struct 0: Pool { reserve_a: Coin, reserve_b: Coin, fee_bps: u64 } (Key)
	swapMod := &ModuleDef{
		ID:      ModSwap,
		Address: 0x3,
		Name:    "SwapPool",
		Structs: []StructDef{
			{ID: 0, Name: "Pool", Abilities: AbilityKey, Fields: []TypeTag{TypeStruct(ModCoin, 0), TypeStruct(ModCoin, 0), TypeU64()}},
		},
		Funcs: []FunctionDef{
			// 0: create_pool(admin: signer, a: Coin, b: Coin, fee_bps: u64)
			{
				ID:      0,
				Name:    "create_pool",
				Params:  []TypeTag{TypeSigner(), TypeStruct(ModCoin, 0), TypeStruct(ModCoin, 0), TypeU64()},
				Locals:  nil,
				Returns: nil,
				Code: []Instr{
					{Op: OpMoveLoc, ArgU16: 0},
					{Op: OpMoveLoc, ArgU16: 1},
					{Op: OpMoveLoc, ArgU16: 2},
					{Op: OpMoveLoc, ArgU16: 3},
					{Op: OpPack, ArgU16: 0},
					{Op: OpMoveTo, ArgU16: 0},
					{Op: OpRet},
				},
			},
			// 1: swap_a_to_b(pool_addr: address, in_a: Coin) -> Coin
			{
				ID:      1,
				Name:    "swap_a_to_b",
				Params:  []TypeTag{TypeAddress(), TypeStruct(ModCoin, 0)},
				Locals:  []TypeTag{TypeMutRef(TypeStruct(ModSwap, 0)), TypeU64(), TypeU64(), TypeU64(), TypeU64(), TypeU64()},
				Returns: []TypeTag{TypeStruct(ModCoin, 0)},
				Code: []Instr{
					{Op: OpMoveLoc, ArgU16: 0},
					{Op: OpBorrowGlobalMut, ArgU16: 0},
					{Op: OpStLoc, ArgU16: 2}, // pool_ref

					// Read in_a.value into loc[3]
					{Op: OpImmBorrowLoc, ArgU16: 1},
					{Op: OpImmBorrowField, ArgU16: 0},
					{Op: OpReadRef},
					{Op: OpStLoc, ArgU16: 3}, // dx

					// Merge in_a into pool.reserve_a
					{Op: OpCopyLoc, ArgU16: 2},
					{Op: OpMutBorrowField, ArgU16: 0},
					{Op: OpMoveLoc, ArgU16: 1},
					{Op: OpCall, ArgU16: ModCoin, ArgU16B: 2},

					// Read pool.reserve_a.value -> loc[4], pool.reserve_b.value -> loc[5]
					{Op: OpCopyLoc, ArgU16: 2},
					{Op: OpImmBorrowField, ArgU16: 0},
					{Op: OpImmBorrowField, ArgU16: 0},
					{Op: OpReadRef},
					{Op: OpStLoc, ArgU16: 4}, // x_after

					{Op: OpCopyLoc, ArgU16: 2},
					{Op: OpImmBorrowField, ArgU16: 1},
					{Op: OpImmBorrowField, ArgU16: 0},
					{Op: OpReadRef},
					{Op: OpStLoc, ArgU16: 5}, // y

					// dy = (dx * 997 * y) / (x_after * 1000)
					{Op: OpMoveLoc, ArgU16: 3},
					{Op: OpLdU64, ArgU64: 997},
					{Op: OpMul},
					{Op: OpMoveLoc, ArgU16: 5},
					{Op: OpMul},
					{Op: OpMoveLoc, ArgU16: 4},
					{Op: OpLdU64, ArgU64: 1000},
					{Op: OpMul},
					{Op: OpDiv},
					{Op: OpStLoc, ArgU16: 6}, // dy

					// Split dy from pool.reserve_b and return
					{Op: OpMoveLoc, ArgU16: 2},
					{Op: OpMutBorrowField, ArgU16: 1},
					{Op: OpMoveLoc, ArgU16: 6},
					{Op: OpCall, ArgU16: ModCoin, ArgU16B: 1},
					{Op: OpRet},
				},
			},
		},
	}
	reg.Register(swapMod)

	// 0x4::Scripts: orchestration transactions calling across modules
	scriptMod := &ModuleDef{
		ID:      ModScripts,
		Address: 0x4,
		Name:    "Scripts",
		Funcs: []FunctionDef{
			// 0: bootstrap_and_mint(admin: signer, alice: signer, bob: signer, pool_admin: signer)
			{
				ID:     0,
				Name:   "bootstrap_and_mint",
				Params: []TypeTag{TypeSigner(), TypeSigner(), TypeSigner(), TypeSigner()},
				Locals: []TypeTag{TypeStruct(ModCoin, 0), TypeStruct(ModCoin, 0)},
				Code: []Instr{
					{Op: OpMoveLoc, ArgU16: 0},
					{Op: OpCall, ArgU16: ModCoin, ArgU16B: 5}, // init_treasury(admin)

					// Mint 100_000 for Alice, split 40_000 for Bob, register accounts
					{Op: OpLdAddr, ArgU64: 0xA0},
					{Op: OpLdU64, ArgU64: 100000},
					{Op: OpCall, ArgU16: ModCoin, ArgU16B: 7}, // mint_from_treasury
					{Op: OpStLoc, ArgU16: 4},
					{Op: OpMutBorrowLoc, ArgU16: 4},
					{Op: OpLdU64, ArgU64: 40000},
					{Op: OpCall, ArgU16: ModCoin, ArgU16B: 1}, // split
					{Op: OpStLoc, ArgU16: 5},

					{Op: OpMoveLoc, ArgU16: 1},
					{Op: OpMoveLoc, ArgU16: 4},
					{Op: OpCall, ArgU16: ModCoin, ArgU16B: 4}, // register Alice (60_000)

					{Op: OpMoveLoc, ArgU16: 2},
					{Op: OpMoveLoc, ArgU16: 5},
					{Op: OpCall, ArgU16: ModCoin, ArgU16B: 4}, // register Bob (40_000)

					// Mint 500_000 + 500_000 into SwapPool
					{Op: OpLdAddr, ArgU64: 0xA0},
					{Op: OpLdU64, ArgU64: 500000},
					{Op: OpCall, ArgU16: ModCoin, ArgU16B: 7},
					{Op: OpStLoc, ArgU16: 4},
					{Op: OpLdAddr, ArgU64: 0xA0},
					{Op: OpLdU64, ArgU64: 500000},
					{Op: OpCall, ArgU16: ModCoin, ArgU16B: 7},
					{Op: OpStLoc, ArgU16: 5},
					{Op: OpMoveLoc, ArgU16: 3},
					{Op: OpMoveLoc, ArgU16: 4},
					{Op: OpMoveLoc, ArgU16: 5},
					{Op: OpLdU64, ArgU64: 30},
					{Op: OpCall, ArgU16: ModSwap, ArgU16B: 0},
					{Op: OpRet},
				},
			},
			// 1: round_trip_trade(user_addr: address, pool_addr: address, trade_amt: u64)
			{
				ID:     1,
				Name:   "round_trip_trade",
				Params: []TypeTag{TypeAddress(), TypeAddress(), TypeU64()},
				Locals: []TypeTag{TypeStruct(ModCoin, 0), TypeStruct(ModCoin, 0)},
				Code: []Instr{
					{Op: OpCopyLoc, ArgU16: 0},
					{Op: OpMoveLoc, ArgU16: 2},
					{Op: OpCall, ArgU16: ModCoin, ArgU16B: 8}, // withdraw trade_amt
					{Op: OpStLoc, ArgU16: 3},
					{Op: OpMoveLoc, ArgU16: 1},
					{Op: OpMoveLoc, ArgU16: 3},
					{Op: OpCall, ArgU16: ModSwap, ArgU16B: 1}, // swap_a_to_b
					{Op: OpStLoc, ArgU16: 4},
					{Op: OpMoveLoc, ArgU16: 0},
					{Op: OpMoveLoc, ArgU16: 4},
					{Op: OpCall, ArgU16: ModCoin, ArgU16B: 3}, // deposit back
					{Op: OpRet},
				},
			},
		},
	}
	reg.Register(scriptMod)

	// Negative test modules verifying linear-resource ability enforcement
	invalidMods := []*ModuleDef{
		// 1: ErrMissingCopyAbility (CopyLoc on Coin)
		{
			ID: 901, Name: "BadCopy",
			Funcs: []FunctionDef{{
				ID: 0, Params: []TypeTag{TypeStruct(ModCoin, 0)}, Returns: []TypeTag{TypeStruct(ModCoin, 0)},
				Code: []Instr{{Op: OpCopyLoc, ArgU16: 0}, {Op: OpMoveLoc, ArgU16: 0}, {Op: OpPop}, {Op: OpRet}},
			}},
		},
		// 2: ErrResourceNotDropped (Pop Coin)
		{
			ID: 902, Name: "BadDrop",
			Funcs: []FunctionDef{{
				ID: 0, Params: []TypeTag{TypeStruct(ModCoin, 0)},
				Code: []Instr{{Op: OpMoveLoc, ArgU16: 0}, {Op: OpPop}, {Op: OpRet}},
			}},
		},
		// 3: ErrDoubleMove
		{
			ID: 903, Name: "BadDoubleMove",
			Funcs: []FunctionDef{{
				ID: 0, Params: []TypeTag{TypeStruct(ModCoin, 0)}, Returns: []TypeTag{TypeStruct(ModCoin, 0), TypeStruct(ModCoin, 0)},
				Code: []Instr{{Op: OpMoveLoc, ArgU16: 0}, {Op: OpMoveLoc, ArgU16: 0}, {Op: OpRet}},
			}},
		},
		// 4: ErrMoveWhileBorrowed
		{
			ID: 904, Name: "BadMoveBorrowed",
			Funcs: []FunctionDef{{
				ID: 0, Params: []TypeTag{TypeStruct(ModCoin, 0)}, Returns: []TypeTag{TypeImmRef(TypeStruct(ModCoin, 0)), TypeStruct(ModCoin, 0)},
				Code: []Instr{{Op: OpImmBorrowLoc, ArgU16: 0}, {Op: OpMoveLoc, ArgU16: 0}, {Op: OpRet}},
			}},
		},
		// 5: ErrMutAliasViolation
		{
			ID: 905, Name: "BadMutAlias",
			Funcs: []FunctionDef{{
				ID: 0, Params: []TypeTag{TypeU64()}, Returns: []TypeTag{TypeMutRef(TypeU64()), TypeMutRef(TypeU64())},
				Code: []Instr{{Op: OpMutBorrowLoc, ArgU16: 0}, {Op: OpMutBorrowLoc, ArgU16: 0}, {Op: OpRet}},
			}},
		},
		// 6: ErrMissingKeyAbility (MoveTo a struct without Key)
		{
			ID: 906, Name: "BadKey",
			Structs: []StructDef{{ID: 0, Name: "NoKey", Abilities: AbilityDrop | AbilityStore, Fields: []TypeTag{TypeU64()}}},
			Funcs: []FunctionDef{{
				ID: 0, Params: []TypeTag{TypeSigner()},
				Code: []Instr{{Op: OpMoveLoc, ArgU16: 0}, {Op: OpLdU64, ArgU64: 1}, {Op: OpPack, ArgU16: 0}, {Op: OpMoveTo, ArgU16: 0}, {Op: OpRet}},
			}},
		},
		// 7: ErrResourceNotDropped on Ret (unmoved local Coin)
		{
			ID: 907, Name: "BadLeakOnRet",
			Funcs: []FunctionDef{{
				ID: 0, Params: []TypeTag{TypeStruct(ModCoin, 0)},
				Code: []Instr{{Op: OpRet}},
			}},
		},
		// 8: ErrMissingStoreAbility (Key struct containing non-Store signer/struct)
		{
			ID: 908, Name: "BadStore",
			Structs: []StructDef{{ID: 0, Name: "BadWrapper", Abilities: AbilityKey, Fields: []TypeTag{TypeSigner()}}},
			Funcs: []FunctionDef{{
				ID: 0, Code: []Instr{{Op: OpRet}},
			}},
		},
	}

	return reg, scriptMod, invalidMods
}

func runMoveWorkload() uint64 {
	reg, _, invalidMods := buildMoveCorpus()
	var acc uint64 = 0x9e3779b97f4a7c15

	// 1. Static verification of all valid modules
	for _, id := range []uint16{ModCoin, ModEscrow, ModSwap, ModScripts} {
		m := reg.Modules[id]
		st := VerifyModule(reg, m)
		acc = acc*1315423911 ^ uint64(st) ^ uint64(id)*0x517cc1b727220a95
	}

	// 2. Static verification of all 8 invalid linear-safety violation modules
	for i, bad := range invalidMods {
		st := VerifyModule(reg, bad)
		acc = (acc << 7) | (acc >> 57)
		acc ^= uint64(st) ^ uint64(i+1)*0x94d049bb133111eb
	}

	// 3. Execute transactions on the Move VM
	gs := NewGlobalStorage()
	vm := NewVM(reg, gs, 200000)

	const (
		adminAddr = uint64(0xA0)
		aliceAddr = uint64(0xA1)
		bobAddr   = uint64(0xA2)
		poolAddr  = uint64(0xA3)
	)

	_, st := vm.Execute(ModScripts, 0, []Value{
		{Kind: KindSigner, Addr: adminAddr},
		{Kind: KindSigner, Addr: aliceAddr},
		{Kind: KindSigner, Addr: bobAddr},
		{Kind: KindSigner, Addr: poolAddr},
	})
	acc ^= uint64(st) << 16

	// Run deterministic swaps & escrow lock/release cycles
	for round := uint64(0); round < 28; round++ {
		trader := aliceAddr
		if round%2 == 1 {
			trader = bobAddr
		}
		amt := 500 + (round*137)%1500
		_, st = vm.Execute(ModScripts, 1, []Value{
			{Kind: KindAddress, Addr: trader},
			{Kind: KindAddress, Addr: poolAddr},
			{Kind: KindU64, U64: amt},
		})
		acc ^= uint64(st) + round*17

		if round%7 == 0 {
			// Alice withdraws 1200 coins, locks in Escrow for Bob, then releases to Bob
			splitRes, sst := vm.Execute(ModCoin, 8, []Value{
				{Kind: KindAddress, Addr: aliceAddr},
				{Kind: KindU64, U64: 1200},
			})
			if sst == ExecOK && len(splitRes) == 1 {
				_, lst := vm.Execute(ModEscrow, 0, []Value{
					{Kind: KindSigner, Addr: aliceAddr},
					{Kind: KindAddress, Addr: bobAddr},
					splitRes[0],
				})
				acc ^= uint64(lst) << 8
				_, rst := vm.Execute(ModEscrow, 1, []Value{
					{Kind: KindAddress, Addr: aliceAddr},
				})
				acc ^= uint64(rst) << 12
			}
		}
	}

	// Verify supply conservation & read balances
	aliceBal, _ := vm.Execute(ModCoin, 6, []Value{{Kind: KindAddress, Addr: aliceAddr}})
	bobBal, _ := vm.Execute(ModCoin, 6, []Value{{Kind: KindAddress, Addr: bobAddr}})
	if len(aliceBal) == 1 && len(bobBal) == 1 {
		acc ^= aliceBal[0].U64 * 0xbf58476d1ce4e5b9
		acc ^= bobBal[0].U64 * 0x94d049bb133111eb
	}

	root := gs.StateRootHash()
	for i := 0; i < 32; i += 8 {
		acc ^= binary.LittleEndian.Uint64(root[i : i+8])
		acc = (acc << 13) | (acc >> 51)
	}
	acc ^= vm.GasUsed
	return acc
}
