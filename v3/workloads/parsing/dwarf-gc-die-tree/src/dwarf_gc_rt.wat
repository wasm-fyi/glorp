(module
  ;; WasmGC DWARF v5 AbbrevTable & DIE Tree with memory64 .debug_str references
  (import "env" "memory" (memory $mem0 i64 1))

  (rec
    (type $AttrSpec (struct
      (field $name i32)
      (field $form i32)
      (field $implicit_const i64)
    ))
    (type $AttrSpecArr (array (mut (ref null $AttrSpec))))
    (type $AbbrevEntry (struct
      (field $code i32)
      (field $tag i32)
      (field $has_children i32)
      (field $n_specs i32)
      (field $specs (ref $AttrSpecArr))
    ))
    (type $AbbrevTbl (array (mut (ref null $AbbrevEntry))))

    (type $AttrVal (sub (struct
      (field $name i32)
      (field $form i32)
    )))
    (type $AttrInt (sub final $AttrVal (struct
      (field $name i32)
      (field $form i32)
      (field $val i64)
    )))
    (type $AttrStrRef (sub final $AttrVal (struct
      (field $name i32)
      (field $form i32)
      (field $str_ptr i64)
      (field $str_len i32)
    )))
    (type $AttrDieRef (sub final $AttrVal (struct
      (field $name i32)
      (field $form i32)
      (field $target_off i64)
    )))
    (type $AttrArr (array (mut (ref null $AttrVal))))

    (type $DIE (struct
      (field $offset i64)
      (field $tag i32)
      (field $abbrev_code i32)
      (field $n_attrs (mut i32))
      (field $attrs (ref $AttrArr))
      (field $first_child (mut (ref null $DIE)))
      (field $last_child (mut (ref null $DIE)))
      (field $next_sibling (mut (ref null $DIE)))
    ))
    (type $DIEPool (array (mut (ref null $DIE))))

    ;; Typed function reference for DWARF attribute form decoding
    (type $FormDecFn (func (param i32 i32 i64 i64) (result (ref $AttrVal))))
  )

  (table $dec_tbl 3 (ref null $FormDecFn))
  (elem declare func $dec_int_form $dec_str_form $dec_ref_form)

  (global $abbrev_tbl (mut (ref null $AbbrevTbl)) (ref.null $AbbrevTbl))
  (global $die_pool (mut (ref null $DIEPool)) (ref.null $DIEPool))
  (global $die_count (mut i32) (i32.const 0))

  (func $dec_int_form (type $FormDecFn) (param $name i32) (param $form i32) (param $v0 i64) (param $v1 i64) (result (ref $AttrVal))
    (struct.new $AttrInt (local.get $name) (local.get $form) (local.get $v0))
  )

  (func $dec_str_form (type $FormDecFn) (param $name i32) (param $form i32) (param $str_ptr i64) (param $str_len i64) (result (ref $AttrVal))
    (struct.new $AttrStrRef (local.get $name) (local.get $form) (local.get $str_ptr) (i32.wrap_i64 (local.get $str_len)))
  )

  (func $dec_ref_form (type $FormDecFn) (param $name i32) (param $form i32) (param $off i64) (param $unused i64) (result (ref $AttrVal))
    (struct.new $AttrDieRef (local.get $name) (local.get $form) (local.get $off))
  )

  (func (export "dwarf_gc_reset") (param $max_abbrevs i32) (param $max_dies i32)
    (table.set $dec_tbl (i32.const 0) (ref.func $dec_int_form))
    (table.set $dec_tbl (i32.const 1) (ref.func $dec_str_form))
    (table.set $dec_tbl (i32.const 2) (ref.func $dec_ref_form))
    (global.set $abbrev_tbl (array.new $AbbrevTbl (ref.null $AbbrevEntry) (local.get $max_abbrevs)))
    (global.set $die_pool (array.new $DIEPool (ref.null $DIE) (local.get $max_dies)))
    (global.set $die_count (i32.const 0))
  )

  (func (export "dwarf_gc_define_abbrev") (param $code i32) (param $tag i32) (param $has_children i32) (param $cap_specs i32)
    (local $tbl (ref $AbbrevTbl))
    (local $specs (ref $AttrSpecArr))
    (local.set $tbl (ref.as_non_null (global.get $abbrev_tbl)))
    (local.set $specs (array.new $AttrSpecArr (ref.null $AttrSpec) (local.get $cap_specs)))
    (array.set $AbbrevTbl (local.get $tbl) (local.get $code)
      (struct.new $AbbrevEntry (local.get $code) (local.get $tag) (local.get $has_children) (i32.const 0) (local.get $specs))
    )
  )

  (func (export "dwarf_gc_add_abbrev_spec") (param $code i32) (param $idx i32) (param $name i32) (param $form i32) (param $imp_const i64)
    (local $tbl (ref $AbbrevTbl))
    (local $entry (ref $AbbrevEntry))
    (local.set $tbl (ref.as_non_null (global.get $abbrev_tbl)))
    (local.set $entry (ref.as_non_null (array.get $AbbrevTbl (local.get $tbl) (local.get $code))))
    (array.set $AttrSpecArr
      (struct.get $AbbrevEntry $specs (local.get $entry))
      (local.get $idx)
      (struct.new $AttrSpec (local.get $name) (local.get $form) (local.get $imp_const))
    )
  )

  (func (export "dwarf_gc_get_abbrev_meta") (param $code i32) (result i64)
    ;; Packs (tag << 32) | (has_children << 16) | n_specs
    (local $tbl (ref $AbbrevTbl))
    (local $entry (ref null $AbbrevEntry))
    (local $nn (ref $AbbrevEntry))
    (local.set $tbl (ref.as_non_null (global.get $abbrev_tbl)))
    (local.set $entry (array.get $AbbrevTbl (local.get $tbl) (local.get $code)))
    (block $miss
      (local.set $nn (br_on_null $miss (local.get $entry)))
      (return
        (i64.or
          (i64.shl (i64.extend_i32_u (struct.get $AbbrevEntry $tag (local.get $nn))) (i64.const 32))
          (i64.or
            (i64.shl (i64.extend_i32_u (struct.get $AbbrevEntry $has_children (local.get $nn))) (i64.const 16))
            (i64.extend_i32_u (array.len (struct.get $AbbrevEntry $specs (local.get $nn))))
          )
        )
      )
    )
    (i64.const -1)
  )

  (func (export "dwarf_gc_get_spec") (param $code i32) (param $idx i32) (param $out_imp_ptr i64) (result i64)
    ;; Returns (name << 32) | form, and writes implicit_const to memory64 [out_imp_ptr]
    (local $tbl (ref $AbbrevTbl))
    (local $entry (ref $AbbrevEntry))
    (local $sp (ref $AttrSpec))
    (local.set $tbl (ref.as_non_null (global.get $abbrev_tbl)))
    (local.set $entry (ref.as_non_null (array.get $AbbrevTbl (local.get $tbl) (local.get $code))))
    (local.set $sp (ref.as_non_null (array.get $AttrSpecArr (struct.get $AbbrevEntry $specs (local.get $entry)) (local.get $idx))))
    (i64.store $mem0 (local.get $out_imp_ptr) (struct.get $AttrSpec $implicit_const (local.get $sp)))
    (i64.or
      (i64.shl (i64.extend_i32_u (struct.get $AttrSpec $name (local.get $sp))) (i64.const 32))
      (i64.extend_i32_u (struct.get $AttrSpec $form (local.get $sp)))
    )
  )

  (func (export "dwarf_gc_alloc_die") (param $off i64) (param $tag i32) (param $abbrev_code i32) (param $cap_attrs i32) (param $parent_id i32) (result i32)
    (local $id i32)
    (local $pool (ref $DIEPool))
    (local $die (ref $DIE))
    (local $parent (ref $DIE))
    (local $prev (ref null $DIE))
    (local.set $id (global.get $die_count))
    (global.set $die_count (i32.add (local.get $id) (i32.const 1)))
    (local.set $die
      (struct.new $DIE
        (local.get $off)
        (local.get $tag)
        (local.get $abbrev_code)
        (i32.const 0)
        (array.new $AttrArr (ref.null $AttrVal) (local.get $cap_attrs))
        (ref.null $DIE)
        (ref.null $DIE)
        (ref.null $DIE)
      )
    )
    (local.set $pool (ref.as_non_null (global.get $die_pool)))
    (array.set $DIEPool (local.get $pool) (local.get $id) (local.get $die))
    (if (i32.ge_s (local.get $parent_id) (i32.const 0))
      (then
        (local.set $parent (ref.as_non_null (array.get $DIEPool (local.get $pool) (local.get $parent_id))))
        (local.set $prev (struct.get $DIE $last_child (local.get $parent)))
        (if (ref.is_null (local.get $prev))
          (then
            (struct.set $DIE $first_child (local.get $parent) (local.get $die))
          )
          (else
            (struct.set $DIE $next_sibling (ref.as_non_null (local.get $prev)) (local.get $die))
          )
        )
        (struct.set $DIE $last_child (local.get $parent) (local.get $die))
      )
    )
    (local.get $id)
  )

  ;; Attach decoded attribute via typed-function-reference (call_ref $FormDecFn)
  ;; kind: 0=int/addr/flag, 1=memory64 .debug_str ref, 2=DIE ref
  (func (export "dwarf_gc_add_attr") (param $die_id i32) (param $kind i32) (param $name i32) (param $form i32) (param $v0 i64) (param $v1 i64)
    (local $pool (ref $DIEPool))
    (local $die (ref $DIE))
    (local $idx i32)
    (local $fn (ref $FormDecFn))
    (local $attr (ref $AttrVal))
    (local.set $pool (ref.as_non_null (global.get $die_pool)))
    (local.set $die (ref.as_non_null (array.get $DIEPool (local.get $pool) (local.get $die_id))))
    (local.set $idx (struct.get $DIE $n_attrs (local.get $die)))
    (struct.set $DIE $n_attrs (local.get $die) (i32.add (local.get $idx) (i32.const 1)))
    (local.set $fn (ref.as_non_null (table.get $dec_tbl (local.get $kind))))
    (local.set $attr (call_ref $FormDecFn (local.get $name) (local.get $form) (local.get $v0) (local.get $v1) (local.get $fn)))
    (array.set $AttrArr (struct.get $DIE $attrs (local.get $die)) (local.get $idx) (local.get $attr))
  )

  ;; Hash a memory64 .debug_str slice directly from $mem0
  (func $hash_mem64_str (param $ptr i64) (param $len i32) (param $h i64) (result i64)
    (local $i i32)
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $len)))
        (local.set $h
          (i64.mul
            (i64.xor (local.get $h) (i64.extend_i32_u (i32.load8_u $mem0 (i64.add (local.get $ptr) (i64.extend_i32_u (local.get $i))))))
            (i64.const 1099511628211)
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $h)
  )

  ;; Recursively walk WasmGC DIE tree and hash tags, offsets, attributes, and memory64 .debug_str strings
  (func $walk_die_tree (param $node (ref null $DIE)) (param $depth i32) (param $h i64) (result i64)
    (local $d (ref $DIE))
    (local $i i32)
    (local $n i32)
    (local $attrs (ref $AttrArr))
    (local $av (ref $AttrVal))
    (local $ai (ref $AttrInt))
    (local $as (ref $AttrStrRef))
    (local $ar (ref $AttrDieRef))
    (local $ch (ref null $DIE))
    (block $null_node
      (local.set $d (br_on_null $null_node (local.get $node)))
      (local.set $h (i64.mul (i64.xor (local.get $h) (struct.get $DIE $offset (local.get $d))) (i64.const 1099511628211)))
      (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (struct.get $DIE $tag (local.get $d)))) (i64.const 1099511628211)))
      (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (local.get $depth))) (i64.const 1099511628211)))

      (local.set $n (struct.get $DIE $n_attrs (local.get $d)))
      (local.set $attrs (struct.get $DIE $attrs (local.get $d)))
      (local.set $i (i32.const 0))
      (block $attr_done
        (loop $attr_lp
          (br_if $attr_done (i32.ge_u (local.get $i) (local.get $n)))
          (local.set $av (ref.as_non_null (array.get $AttrArr (local.get $attrs) (local.get $i))))
          (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (struct.get $AttrVal $name (local.get $av)))) (i64.const 1099511628211)))
          (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (struct.get $AttrVal $form (local.get $av)))) (i64.const 1099511628211)))

          (if (ref.test (ref $AttrInt) (local.get $av))
            (then
              (local.set $ai (ref.cast (ref $AttrInt) (local.get $av)))
              (local.set $h (i64.mul (i64.xor (local.get $h) (struct.get $AttrInt $val (local.get $ai))) (i64.const 1099511628211)))
            )
          )
          (if (ref.test (ref $AttrStrRef) (local.get $av))
            (then
              (local.set $as (ref.cast (ref $AttrStrRef) (local.get $av)))
              (local.set $h
                (call $hash_mem64_str
                  (struct.get $AttrStrRef $str_ptr (local.get $as))
                  (struct.get $AttrStrRef $str_len (local.get $as))
                  (local.get $h)
                )
              )
            )
          )
          (if (ref.test (ref $AttrDieRef) (local.get $av))
            (then
              (local.set $ar (ref.cast (ref $AttrDieRef) (local.get $av)))
              (local.set $h (i64.mul (i64.xor (local.get $h) (struct.get $AttrDieRef $target_off (local.get $ar))) (i64.const 1099511628211)))
            )
          )

          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $attr_lp)
        )
      )

      (local.set $ch (struct.get $DIE $first_child (local.get $d)))
      (block $ch_done
        (loop $ch_lp
          (br_if $ch_done (ref.is_null (local.get $ch)))
          (local.set $h (call $walk_die_tree (local.get $ch) (i32.add (local.get $depth) (i32.const 1)) (local.get $h)))
          (local.set $ch (struct.get $DIE $next_sibling (ref.as_non_null (local.get $ch))))
          (br $ch_lp)
        )
      )
    )
    (local.get $h)
  )

  (func (export "dwarf_gc_digest_tree") (param $root_id i32) (result i64)
    (local $pool (ref $DIEPool))
    (local $root (ref null $DIE))
    (local.set $pool (ref.as_non_null (global.get $die_pool)))
    (local.set $root (array.get $DIEPool (local.get $pool) (local.get $root_id)))
    (call $walk_die_tree (local.get $root) (i32.const 0) (i64.const -3750763034362895579))
  )
)
