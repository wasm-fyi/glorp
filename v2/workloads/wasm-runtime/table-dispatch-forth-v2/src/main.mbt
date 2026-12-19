fn hash_vm_state(vm : ForthVm, sp : Int, rp : Int, pc : Int) -> UInt64 {
  let mut h = vm.out_acc
  h = (h ^ sp.to_int64().reinterpret_as_uint64()) * 1099511628211UL
  h = (h ^ rp.to_int64().reinterpret_as_uint64()) * 1099511628211UL
  h = (h ^ pc.to_int64().reinterpret_as_uint64()) * 1099511628211UL
  h = (h ^ vm.steps.to_int64().reinterpret_as_uint64()) * 1099511628211UL
  for i = 0; i < sp; i = i + 1 {
    h = (h ^ vm.dstack[i].to_int64().reinterpret_as_uint64()) * 1099511628211UL
  }
  for i = 0; i < vm.here && i < 1024; i = i + 1 {
    h = (h ^ vm.mem[i].to_int64().reinterpret_as_uint64()) * 1099511628211UL
  }
  h
}

pub fn benchmark() -> UInt64 {
  let vm = ForthVm::new()
  let core = install_core_words(vm)

  let prog1 =
    #|: SQUARE DUP * ;
    #|: CUBE DUP SQUARE * ;
    #|: FIB ( n -- fib_n )
    #|  DUP 2 < IF EXIT THEN
    #|  0 1 ROT 1 DO
    #|    OVER + SWAP
    #|  LOOP NIP ;
    #|: GCD ( a b -- g )
    #|  BEGIN DUP 0<> WHILE
    #|    SWAP OVER MOD
    #|  REPEAT DROP ;
    #|: FACT ( n -- n! )
    #|  1 SWAP 1+ 1 DO I * LOOP ;
    #|28 FIB .
    #|1071 462 GCD .
    #|12 FACT .
    #|7 CUBE 5 SQUARE + .
    #|;
  let prog1_clean =
    #|: SQUARE DUP * ;
    #|: CUBE DUP SQUARE * ;
    #|: FIB
    #|  DUP 2 < IF EXIT THEN
    #|  0 1 ROT 1 DO
    #|    OVER + SWAP
    #|  LOOP NIP ;
    #|: GCD
    #|  BEGIN DUP 0<> WHILE
    #|    SWAP OVER MOD
    #|  REPEAT DROP ;
    #|: FACT
    #|  1 SWAP 1+ 1 DO I * LOOP ;
    #|28 FIB .
    #|1071 462 GCD .
    #|12 FACT .
    #|7 CUBE 5 SQUARE + .
  let _ = prog1

  let prog2_sieve =
    #|VARIABLE FLAGS
    #|512 ALLOT
    #|: SIEVE
    #|  512 0 DO 1 FLAGS I + C! LOOP
    #|  0 FLAGS 0 + C!
    #|  0 FLAGS 1 + C!
    #|  23 2 DO
    #|    FLAGS I + C@ IF
    #|      512 I I * DO
    #|        0 FLAGS I + C!
    #|      J +LOOP
    #|    THEN
    #|  LOOP
    #|  0 0
    #|  512 2 DO
    #|    FLAGS I + C@ IF
    #|      SWAP 1+ SWAP I +
    #|    THEN
    #|  LOOP ;
    #|SIEVE . .
  let prog3_crc_sort =
    #|VARIABLE ARR
    #|128 ALLOT
    #|: SEED-ARR
    #|  0x13572468
    #|  64 0 DO
    #|    1664525 * 1013904223 +
    #|    DUP 0xFFFF AND ARR I + !
    #|  LOOP DROP ;
    #|: SORT-ARR
    #|  63 0 DO
    #|    64 I 1+ DO
    #|      ARR J + @ ARR I + @ > IF
    #|        ARR J + @ ARR I + @
    #|        ARR J + ! ARR I + !
    #|      THEN
    #|    LOOP
    #|  LOOP ;
    #|: CRC32-BYTE
    #|  XOR
    #|  8 0 DO
    #|    DUP 1 AND IF
    #|      1 RSHIFT 0xEDB88320 XOR
    #|    ELSE
    #|      1 RSHIFT
    #|    THEN
    #|  LOOP ;
    #|: HASH-ARR
    #|  0xFFFFFFFF
    #|  64 0 DO
    #|    ARR I + @ 0xFF AND CRC32-BYTE
    #|    ARR I + @ 8 RSHIFT 0xFF AND CRC32-BYTE
    #|  LOOP
    #|  INVERT ;
    #|SEED-ARR SORT-ARR HASH-ARR .
    #|ARR 0 + @ . ARR 63 + @ .
  let prog4_mat =
    #|VARIABLE VECA
    #|64 ALLOT
    #|VARIABLE VECB
    #|64 ALLOT
    #|: FILL-VECS
    #|  64 0 DO
    #|    I 7 * 13 + SEXT8 VECA I + !
    #|    I 11 * 5 - SEXT8 VECB I + !
    #|  LOOP ;
    #|: DOT64
    #|  0
    #|  64 0 DO
    #|    VECA I + @ VECB I + @ * +
    #|  LOOP ;
    #|FILL-VECS DOT64 .

  let mut acc = 0x517CC1B727220A95UL
  let entries = [
    compile_forth(vm, core, prog1_clean),
    compile_forth(vm, core, prog2_sieve),
    compile_forth(vm, core, prog3_crc_sort),
    compile_forth(vm, core, prog4_mat),
  ]

  for rep = 0; rep < 8; rep = rep + 1 {
    for idx = 0; idx < entries.length(); idx = idx + 1 {
      let (sp, rp, pc) = vm.run(entries[idx], 200000)
      acc = acc ^ hash_vm_state(vm, sp, rp, pc)
      acc = acc * 1099511628211UL
    }
  }
  acc ^ (vm.handlers.length().to_int64().reinterpret_as_uint64() << 32)
}
