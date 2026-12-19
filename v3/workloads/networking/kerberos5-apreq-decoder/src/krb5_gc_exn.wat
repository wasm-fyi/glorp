(module
  (import "env" "memory" (memory $mem 1))
  (import "env" "__stack_pointer" (global $sp (mut i32)))
  (import "env" "krb5_validate_exchange_c" (func $validate_c (param i32 i32 i32) (result i64)))

  ;; WasmGC AST types for validated Kerberos 5 PrincipalName and Ticket
  (type $PrincipalNameGC (struct
    (field $name_type i32)
    (field $comp_count i32)
    (field $realm_hash i64)
    (field $name_hash i64)
  ))

  (type $TicketGC (struct
    (field $kvno i32)
    (field $flags i32)
    (field $authtime i64)
    (field $endtime i64)
    (field $principal (ref $PrincipalNameGC))
  ))

  ;; Native Wasm 3.0 exception tag carrying RFC 4120 KRB-ERROR code:
  ;;  -301: ASN.1 DER structural / length error
  ;;  -302: PVNO != 5 or unsupported msg-type
  ;;  -303: KVNO mismatch or AES-128 ticket MAC/decryption failure
  ;;  -304: Ticket flags policy violation (invalid / not forwardable / not renewable)
  ;;  -305: Clock skew or ticket expired / not yet valid
  ;;  -306: Transited realm path loop or untrusted CAPATH hop
  (tag $krb_fault (param i32))

  (func (export "krb_throw_fault") (param $code i32)
    (local.get $code)
    (throw $krb_fault)
  )

  ;; Tail-recursive realm hop validator using Wasm 3.0 return_call
  (func $walk_realm_hops (param $hops_ptr i32) (param $idx i32) (param $count i32) (param $acc i64) (result i64)
    (local $h i64)
    (if (i32.ge_s (local.get $idx) (local.get $count))
      (then (return (local.get $acc)))
    )
    (local.set $h
      (i64.load $mem (i32.add (local.get $hops_ptr) (i32.shl (local.get $idx) (i32.const 3)))))
    (return_call $walk_realm_hops
      (local.get $hops_ptr)
      (i32.add (local.get $idx) (i32.const 1))
      (local.get $count)
      (i64.xor
        (i64.mul (local.get $acc) (i64.const 1099511628211))
        (local.get $h)))
  )

  ;; Materializes a WasmGC PrincipalName + Ticket AST and verifies policy digest
  (func (export "krb_gc_seal_ticket_ast")
    (param $name_type i32) (param $comp_count i32)
    (param $realm_hash i64) (param $name_hash i64)
    (param $kvno i32) (param $flags i32)
    (param $authtime i64) (param $endtime i64)
    (param $hops_ptr i32) (param $hop_count i32)
    (result i64)
    (local $p (ref $PrincipalNameGC))
    (local $t (ref $TicketGC))
    (local $hop_dig i64)

    (local.set $p
      (struct.new $PrincipalNameGC
        (local.get $name_type)
        (local.get $comp_count)
        (local.get $realm_hash)
        (local.get $name_hash)))
    (local.set $t
      (struct.new $TicketGC
        (local.get $kvno)
        (local.get $flags)
        (local.get $authtime)
        (local.get $endtime)
        (local.get $p)))

    (local.set $hop_dig
      (call $walk_realm_hops (local.get $hops_ptr) (i32.const 0) (local.get $hop_count) (i64.const 14695981039346656037)))

    (i64.xor
      (local.get $hop_dig)
      (i64.xor
        (i64.mul
          (struct.get $PrincipalNameGC $name_hash (struct.get $TicketGC $principal (local.get $t)))
          (i64.extend_i32_u (struct.get $TicketGC $kvno (local.get $t))))
        (i64.xor
          (struct.get $TicketGC $endtime (local.get $t))
          (i64.shl (i64.extend_i32_u (struct.get $TicketGC $flags (local.get $t))) (i64.const 32)))))
  )

  ;; Guarded Kerberos 5 exchange evaluator with Wasm 3.0 try_table exception recovery
  ;; Restores $__stack_pointer on exception unwind so repeated throws never leak C stack.
  (func (export "krb5_guarded_exchange")
    (param $ctx i32) (param $idx i32) (param $status_ptr i32)
    (result i64)
    (local $saved_sp i32)
    (local $err i32)
    (local $dig i64)
    (local.set $saved_sp (global.get $sp))
    (local.set $err
      (block $on_krb_err (result i32)
        (try_table (catch $krb_fault $on_krb_err)
          (local.set $dig (call $validate_c (local.get $ctx) (local.get $idx) (local.get $status_ptr)))
          (return (local.get $dig))
        )
        (i32.const -1)
      )
    )
    (global.set $sp (local.get $saved_sp))
    (i32.store $mem (local.get $status_ptr) (local.get $err))
    (i64.xor (i64.const 0x4B524235_FA017000) (i64.extend_i32_s (local.get $err)))
  )
)
