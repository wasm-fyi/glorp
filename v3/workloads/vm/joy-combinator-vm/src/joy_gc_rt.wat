(module
  (import "env" "memory" (memory $m0 1))

  (rec
    ;; Joy WasmGC Value & Linked Quotation List Hierarchy
    (type $Val (sub (struct (field $tag i32))))
    ;; tag=1: IntVal
    (type $IntVal (sub final $Val (struct (field $tag i32) (field $v i64))))
    ;; tag=2: BoolVal
    (type $BoolVal (sub final $Val (struct (field $tag i32) (field $b i32))))
    ;; tag=3: OpVal
    (type $OpVal (sub final $Val (struct (field $tag i32) (field $op i32))))
    ;; Linked cons cell for both Joy data stack and quoted programs
    (type $ListCell (struct (field $car (ref $Val)) (field $cdr (ref null $ListCell))))
    ;; tag=4: QuoteVal (first-class quoted list)
    (type $QuoteVal (sub final $Val (struct (field $tag i32) (field $head (ref null $ListCell)))))

    ;; Typed function reference for tail-call quotation & combinator execution:
    ;; (stack, program) -> new_stack
    (type $JoyCont (func (param (ref null $ListCell)) (param (ref null $ListCell)) (result (ref null $ListCell))))
  )

  (table $joy_tbl 2 (ref null $JoyCont))

  ;; Opcodes in $OpVal:
  ;;   1 = DUP      2 = POP      3 = SWAP     4 = ROLLUP   5 = ROLLDOWN
  ;;   6 = ADD      7 = SUB      8 = MUL      9 = DIV     10 = REM
  ;;  11 = LT      12 = GT      13 = EQ      14 = NULL    15 = SMALL
  ;;  16 = CONS    17 = UNCONS  18 = SWONS   19 = FIRST   20 = REST
  ;;  21 = CONCAT  22 = ENCONCAT 23 = SIZE
  ;;  24 = I       25 = DIP     26 = IFTE    27 = TIMES
  ;;  28 = LINREC  29 = BINREC  30 = MAP     31 = FILTER  32 = FOLD
  ;;  33 = SPLIT

  (func $push (param $st (ref null $ListCell)) (param $v (ref $Val)) (result (ref $ListCell))
    (struct.new $ListCell (local.get $v) (local.get $st))
  )

  (func $car (param $st (ref null $ListCell)) (result (ref $Val))
    (struct.get $ListCell $car (ref.as_non_null (local.get $st)))
  )

  (func $cdr (param $st (ref null $ListCell)) (result (ref null $ListCell))
    (struct.get $ListCell $cdr (ref.as_non_null (local.get $st)))
  )

  (func $as_int (param $v (ref $Val)) (result i64)
    (struct.get $IntVal $v (ref.cast (ref $IntVal) (local.get $v)))
  )

  (func $as_bool (param $v (ref $Val)) (result i32)
    (local $bv (ref $BoolVal))
    (block $not_b
      (block $is_b (result (ref $BoolVal))
        (drop (br_on_cast $is_b (ref $Val) (ref $BoolVal) (local.get $v)))
        (br $not_b)
      )
      (local.set $bv)
      (return (struct.get $BoolVal $b (local.get $bv)))
    )
    (i64.ne (call $as_int (local.get $v)) (i64.const 0))
  )

  (func $as_quote (param $v (ref $Val)) (result (ref null $ListCell))
    (struct.get $QuoteVal $head (ref.cast (ref $QuoteVal) (local.get $v)))
  )

  (func $reverse_list (param $lst (ref null $ListCell)) (result (ref null $ListCell))
    (local $acc (ref null $ListCell))
    (local $cur (ref null $ListCell))
    (local.set $acc (ref.null $ListCell))
    (local.set $cur (local.get $lst))
    (block $done
      (loop $lp
        (br_if $done (ref.is_null (local.get $cur)))
        (local.set $acc (struct.new $ListCell (call $car (local.get $cur)) (local.get $acc)))
        (local.set $cur (call $cdr (local.get $cur)))
        (br $lp)
      )
    )
    (local.get $acc)
  )

  (func $concat_list (param $a (ref null $ListCell)) (param $b (ref null $ListCell)) (result (ref null $ListCell))
    (local $rev (ref null $ListCell))
    (local $acc (ref null $ListCell))
    (local.set $rev (call $reverse_list (local.get $a)))
    (local.set $acc (local.get $b))
    (block $done
      (loop $lp
        (br_if $done (ref.is_null (local.get $rev)))
        (local.set $acc (struct.new $ListCell (call $car (local.get $rev)) (local.get $acc)))
        (local.set $rev (call $cdr (local.get $rev)))
        (br $lp)
      )
    )
    (local.get $acc)
  )

  (func $list_len (param $lst (ref null $ListCell)) (result i32)
    (local $n i32)
    (local.set $n (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (ref.is_null (local.get $lst)))
        (local.set $n (i32.add (local.get $n) (i32.const 1)))
        (local.set $lst (call $cdr (local.get $lst)))
        (br $lp)
      )
    )
    (local.get $n)
  )

  ;; Linear recursion combinator: if P(st) then T(st) else (R1(st) -> linrec -> R2)
  (func $do_linrec
    (param $st (ref null $ListCell))
    (param $p (ref null $ListCell)) (param $t (ref null $ListCell))
    (param $r1 (ref null $ListCell)) (param $r2 (ref null $ListCell))
    (result (ref null $ListCell))
    (local $pst (ref null $ListCell))
    (local.set $pst (call $joy_eval (local.get $st) (local.get $p)))
    (if (call $as_bool (call $car (local.get $pst)))
      (then (return_call $joy_eval (local.get $st) (local.get $t)))
    )
    (local.set $st (call $joy_eval (local.get $st) (local.get $r1)))
    (local.set $st (call $do_linrec (local.get $st) (local.get $p) (local.get $t) (local.get $r1) (local.get $r2)))
    (return_call $joy_eval (local.get $st) (local.get $r2))
  )

  ;; Binary recursion combinator: if P(st) then T(st) else (R1(st) produces [x1, x2], recurse on both, R2)
  (func $do_binrec
    (param $st (ref null $ListCell))
    (param $p (ref null $ListCell)) (param $t (ref null $ListCell))
    (param $r1 (ref null $ListCell)) (param $r2 (ref null $ListCell))
    (result (ref null $ListCell))
    (local $pst (ref null $ListCell))
    (local $split_st (ref null $ListCell))
    (local $v_top (ref $Val))
    (local $v_sec (ref $Val))
    (local $rest (ref null $ListCell))
    (local $s1 (ref null $ListCell))
    (local $s2 (ref null $ListCell))

    (local.set $pst (call $joy_eval (local.get $st) (local.get $p)))
    (if (call $as_bool (call $car (local.get $pst)))
      (then (return_call $joy_eval (local.get $st) (local.get $t)))
    )
    ;; Run R1 on st -> leaves two subproblems on top of rest
    (local.set $split_st (call $joy_eval (local.get $st) (local.get $r1)))
    (local.set $v_top (call $car (local.get $split_st)))
    (local.set $v_sec (call $car (call $cdr (local.get $split_st))))
    (local.set $rest (call $cdr (call $cdr (local.get $split_st))))

    (local.set $s1 (call $do_binrec (call $push (local.get $rest) (local.get $v_sec)) (local.get $p) (local.get $t) (local.get $r1) (local.get $r2)))
    (local.set $s2 (call $do_binrec (call $push (local.get $rest) (local.get $v_top)) (local.get $p) (local.get $t) (local.get $r1) (local.get $r2)))
    ;; Combine results: push s1's top and s2's top onto rest, then tail-call R2!
    (local.set $st (call $push (call $push (local.get $rest) (call $car (local.get $s1))) (call $car (local.get $s2))))
    (return_call $joy_eval (local.get $st) (local.get $r2))
  )

  ;; Execute Joy quotation `prog` on `stack` via tail-call (return_call / return_call_ref)!
  (func $joy_eval (type $JoyCont) (param $st (ref null $ListCell)) (param $prog (ref null $ListCell)) (result (ref null $ListCell))
    (local $item (ref $Val))
    (local $rest_prog (ref null $ListCell))
    (local $opv (ref $OpVal))
    (local $op i32)
    (local $a (ref $Val))
    (local $b (ref $Val))
    (local $c (ref $Val))
    (local $d (ref $Val))
    (local $q1 (ref null $ListCell))
    (local $q2 (ref null $ListCell))
    (local $q3 (ref null $ListCell))
    (local $q4 (ref null $ListCell))
    (local $qv (ref $QuoteVal))
    (local $x i64)
    (local $y i64)
    (local $acc (ref null $ListCell))
    (local $acc2 (ref null $ListCell))
    (local $sub_st (ref null $ListCell))
    (local $i i32)

    (if (ref.is_null (local.get $prog)) (then (return (local.get $st))))
    (local.set $item (call $car (local.get $prog)))
    (local.set $rest_prog (call $cdr (local.get $prog)))

    ;; Non-OpVal literals (IntVal, BoolVal, QuoteVal): push onto data stack and tail-call!
    (block $is_op
      (block $cast_op (result (ref $OpVal))
        (drop (br_on_cast $cast_op (ref $Val) (ref $OpVal) (local.get $item)))
        ;; Literal: push onto stack
        (return_call $joy_eval (call $push (local.get $st) (local.get $item)) (local.get $rest_prog))
      )
      (local.set $opv)
    )
    (local.set $op (struct.get $OpVal $op (local.get $opv)))

    ;; 1: DUP
    (if (i32.eq (local.get $op) (i32.const 1))
      (then (return_call $joy_eval (call $push (local.get $st) (call $car (local.get $st))) (local.get $rest_prog)))
    )
    ;; 2: POP
    (if (i32.eq (local.get $op) (i32.const 2))
      (then (return_call $joy_eval (call $cdr (local.get $st)) (local.get $rest_prog)))
    )
    ;; 3: SWAP (a b -> b a)
    (if (i32.eq (local.get $op) (i32.const 3))
      (then
        (local.set $a (call $car (local.get $st)))
        (local.set $b (call $car (call $cdr (local.get $st))))
        (return_call $joy_eval (call $push (call $push (call $cdr (call $cdr (local.get $st))) (local.get $a)) (local.get $b)) (local.get $rest_prog))
      )
    )
    ;; 4: ROLLUP (x y z -> z x y)
    (if (i32.eq (local.get $op) (i32.const 4))
      (then
        (local.set $c (call $car (local.get $st)))
        (local.set $b (call $car (call $cdr (local.get $st))))
        (local.set $a (call $car (call $cdr (call $cdr (local.get $st)))))
        (local.set $st (call $cdr (call $cdr (call $cdr (local.get $st)))))
        (return_call $joy_eval (call $push (call $push (call $push (local.get $st) (local.get $c)) (local.get $a)) (local.get $b)) (local.get $rest_prog))
      )
    )
    ;; 5: ROLLDOWN (x y z -> y z x)
    (if (i32.eq (local.get $op) (i32.const 5))
      (then
        (local.set $c (call $car (local.get $st)))
        (local.set $b (call $car (call $cdr (local.get $st))))
        (local.set $a (call $car (call $cdr (call $cdr (local.get $st)))))
        (local.set $st (call $cdr (call $cdr (call $cdr (local.get $st)))))
        (return_call $joy_eval (call $push (call $push (call $push (local.get $st) (local.get $b)) (local.get $c)) (local.get $a)) (local.get $rest_prog))
      )
    )

    ;; 6..13: Binary integer arithmetic & comparisons (next op top -> result)
    (if (i32.and (i32.ge_u (local.get $op) (i32.const 6)) (i32.le_u (local.get $op) (i32.const 13)))
      (then
        (local.set $y (call $as_int (call $car (local.get $st))))
        (local.set $x (call $as_int (call $car (call $cdr (local.get $st)))))
        (local.set $st (call $cdr (call $cdr (local.get $st))))
        (if (i32.le_u (local.get $op) (i32.const 10))
          (then
            (if (i32.eq (local.get $op) (i32.const 6))  (then (local.set $x (i64.add (local.get $x) (local.get $y)))))
            (if (i32.eq (local.get $op) (i32.const 7))  (then (local.set $x (i64.sub (local.get $x) (local.get $y)))))
            (if (i32.eq (local.get $op) (i32.const 8))  (then (local.set $x (i64.mul (local.get $x) (local.get $y)))))
            (if (i32.eq (local.get $op) (i32.const 9))  (then (local.set $x (i64.div_s (local.get $x) (local.get $y)))))
            (if (i32.eq (local.get $op) (i32.const 10)) (then (local.set $x (i64.rem_s (local.get $x) (local.get $y)))))
            (return_call $joy_eval (call $push (local.get $st) (struct.new $IntVal (i32.const 1) (local.get $x))) (local.get $rest_prog))
          )
          (else
            (local.set $i (i32.const 0))
            (if (i32.eq (local.get $op) (i32.const 11)) (then (local.set $i (i64.lt_s (local.get $x) (local.get $y)))))
            (if (i32.eq (local.get $op) (i32.const 12)) (then (local.set $i (i64.gt_s (local.get $x) (local.get $y)))))
            (if (i32.eq (local.get $op) (i32.const 13)) (then (local.set $i (i64.eq (local.get $x) (local.get $y)))))
            (return_call $joy_eval (call $push (local.get $st) (struct.new $BoolVal (i32.const 2) (local.get $i))) (local.get $rest_prog))
          )
        )
      )
    )

    ;; 14: NULL
    (if (i32.eq (local.get $op) (i32.const 14))
      (then
        (local.set $a (call $car (local.get $st)))
        (local.set $st (call $cdr (local.get $st)))
        (block $not_q
          (block $is_q (result (ref $QuoteVal))
            (drop (br_on_cast $is_q (ref $Val) (ref $QuoteVal) (local.get $a)))
            (br $not_q)
          )
          (local.set $qv)
          (local.set $i (ref.is_null (struct.get $QuoteVal $head (local.get $qv))))
          (return_call $joy_eval (call $push (local.get $st) (struct.new $BoolVal (i32.const 2) (local.get $i))) (local.get $rest_prog))
        )
        (return_call $joy_eval (call $push (local.get $st) (struct.new $BoolVal (i32.const 2) (i64.eqz (call $as_int (local.get $a))))) (local.get $rest_prog))
      )
    )

    ;; 15: SMALL (<= 1 element or <= 1 int)
    (if (i32.eq (local.get $op) (i32.const 15))
      (then
        (local.set $a (call $car (local.get $st)))
        (local.set $st (call $cdr (local.get $st)))
        (block $not_q
          (block $is_q (result (ref $QuoteVal))
            (drop (br_on_cast $is_q (ref $Val) (ref $QuoteVal) (local.get $a)))
            (br $not_q)
          )
          (local.set $qv)
          (local.set $q1 (struct.get $QuoteVal $head (local.get $qv)))
          (local.set $i (if (result i32) (ref.is_null (local.get $q1))
            (then (i32.const 1))
            (else (ref.is_null (call $cdr (local.get $q1))))))
          (return_call $joy_eval (call $push (local.get $st) (struct.new $BoolVal (i32.const 2) (local.get $i))) (local.get $rest_prog))
        )
        (return_call $joy_eval (call $push (local.get $st) (struct.new $BoolVal (i32.const 2) (i64.le_s (call $as_int (local.get $a)) (i64.const 1)))) (local.get $rest_prog))
      )
    )

    ;; 16: CONS (elem [list] -> [elem ..list])
    (if (i32.eq (local.get $op) (i32.const 16))
      (then
        (local.set $q1 (call $as_quote (call $car (local.get $st))))
        (local.set $a  (call $car (call $cdr (local.get $st))))
        (local.set $st (call $cdr (call $cdr (local.get $st))))
        (return_call $joy_eval (call $push (local.get $st) (struct.new $QuoteVal (i32.const 4) (call $push (local.get $q1) (local.get $a)))) (local.get $rest_prog))
      )
    )

    ;; 17: UNCONS ([h ..t] -> h [t])
    (if (i32.eq (local.get $op) (i32.const 17))
      (then
        (local.set $q1 (call $as_quote (call $car (local.get $st))))
        (local.set $st (call $cdr (local.get $st)))
        (return_call $joy_eval
          (call $push (call $push (local.get $st) (call $car (local.get $q1))) (struct.new $QuoteVal (i32.const 4) (call $cdr (local.get $q1))))
          (local.get $rest_prog))
      )
    )

    ;; 18: SWONS ([list] elem -> [elem ..list])
    (if (i32.eq (local.get $op) (i32.const 18))
      (then
        (local.set $a  (call $car (local.get $st)))
        (local.set $q1 (call $as_quote (call $car (call $cdr (local.get $st)))))
        (local.set $st (call $cdr (call $cdr (local.get $st))))
        (return_call $joy_eval (call $push (local.get $st) (struct.new $QuoteVal (i32.const 4) (call $push (local.get $q1) (local.get $a)))) (local.get $rest_prog))
      )
    )

    ;; 19: FIRST
    (if (i32.eq (local.get $op) (i32.const 19))
      (then
        (local.set $q1 (call $as_quote (call $car (local.get $st))))
        (return_call $joy_eval (call $push (call $cdr (local.get $st)) (call $car (local.get $q1))) (local.get $rest_prog))
      )
    )

    ;; 20: REST
    (if (i32.eq (local.get $op) (i32.const 20))
      (then
        (local.set $q1 (call $as_quote (call $car (local.get $st))))
        (return_call $joy_eval (call $push (call $cdr (local.get $st)) (struct.new $QuoteVal (i32.const 4) (call $cdr (local.get $q1)))) (local.get $rest_prog))
      )
    )

    ;; 21: CONCAT ([A] [B] -> [A ++ B])
    (if (i32.eq (local.get $op) (i32.const 21))
      (then
        (local.set $q2 (call $as_quote (call $car (local.get $st))))
        (local.set $q1 (call $as_quote (call $car (call $cdr (local.get $st)))))
        (local.set $st (call $cdr (call $cdr (local.get $st))))
        (return_call $joy_eval (call $push (local.get $st) (struct.new $QuoteVal (i32.const 4) (call $concat_list (local.get $q1) (local.get $q2)))) (local.get $rest_prog))
      )
    )

    ;; 22: ENCONCAT (elem [A] [B] -> [A ++ [elem] ++ B]) (used by binrec quicksort!)
    (if (i32.eq (local.get $op) (i32.const 22))
      (then
        (local.set $q2 (call $as_quote (call $car (local.get $st))))
        (local.set $q1 (call $as_quote (call $car (call $cdr (local.get $st)))))
        (local.set $a  (call $car (call $cdr (call $cdr (local.get $st)))))
        (local.set $st (call $cdr (call $cdr (call $cdr (local.get $st)))))
        (return_call $joy_eval
          (call $push (local.get $st) (struct.new $QuoteVal (i32.const 4) (call $concat_list (local.get $q1) (call $push (local.get $q2) (local.get $a)))))
          (local.get $rest_prog))
      )
    )

    ;; 23: SIZE
    (if (i32.eq (local.get $op) (i32.const 23))
      (then
        (local.set $q1 (call $as_quote (call $car (local.get $st))))
        (return_call $joy_eval (call $push (call $cdr (local.get $st)) (struct.new $IntVal (i32.const 1) (i64.extend_i32_s (call $list_len (local.get $q1))))) (local.get $rest_prog))
      )
    )

    ;; 24: I combinator ([P] i -> execute P, then rest_prog via return_call_ref!)
    (if (i32.eq (local.get $op) (i32.const 24))
      (then
        (local.set $q1 (call $as_quote (call $car (local.get $st))))
        (local.set $st (call $cdr (local.get $st)))
        (return_call_ref $JoyCont
          (call $joy_eval (local.get $st) (local.get $q1))
          (local.get $rest_prog)
          (ref.cast (ref $JoyCont) (table.get $joy_tbl (i32.const 0)))
        )
      )
    )

    ;; 25: DIP (x [P] dip -> eval(rest, P), push x)
    (if (i32.eq (local.get $op) (i32.const 25))
      (then
        (local.set $q1 (call $as_quote (call $car (local.get $st))))
        (local.set $a  (call $car (call $cdr (local.get $st))))
        (local.set $st (call $cdr (call $cdr (local.get $st))))
        (local.set $st (call $joy_eval (local.get $st) (local.get $q1)))
        (return_call $joy_eval (call $push (local.get $st) (local.get $a)) (local.get $rest_prog))
      )
    )

    ;; 26: IFTE ([B] [T] [E] ifte)
    (if (i32.eq (local.get $op) (i32.const 26))
      (then
        (local.set $q3 (call $as_quote (call $car (local.get $st))))
        (local.set $q2 (call $as_quote (call $car (call $cdr (local.get $st)))))
        (local.set $q1 (call $as_quote (call $car (call $cdr (call $cdr (local.get $st))))))
        (local.set $st (call $cdr (call $cdr (call $cdr (local.get $st)))))
        (local.set $sub_st (call $joy_eval (local.get $st) (local.get $q1)))
        (local.set $st
          (if (result (ref null $ListCell)) (call $as_bool (call $car (local.get $sub_st)))
            (then (call $joy_eval (local.get $st) (local.get $q2)))
            (else (call $joy_eval (local.get $st) (local.get $q3)))
          )
        )
        (return_call $joy_eval (local.get $st) (local.get $rest_prog))
      )
    )

    ;; 27: TIMES (n [P] times)
    (if (i32.eq (local.get $op) (i32.const 27))
      (then
        (local.set $q1 (call $as_quote (call $car (local.get $st))))
        (local.set $i (i32.wrap_i64 (call $as_int (call $car (call $cdr (local.get $st))))))
        (local.set $st (call $cdr (call $cdr (local.get $st))))
        (block $td
          (loop $tl
            (br_if $td (i32.le_s (local.get $i) (i32.const 0)))
            (local.set $st (call $joy_eval (local.get $st) (local.get $q1)))
            (local.set $i (i32.sub (local.get $i) (i32.const 1)))
            (br $tl)
          )
        )
        (return_call $joy_eval (local.get $st) (local.get $rest_prog))
      )
    )

    ;; 28: LINREC ([P] [T] [R1] [R2] linrec)
    (if (i32.eq (local.get $op) (i32.const 28))
      (then
        (local.set $q4 (call $as_quote (call $car (local.get $st))))
        (local.set $q3 (call $as_quote (call $car (call $cdr (local.get $st)))))
        (local.set $q2 (call $as_quote (call $car (call $cdr (call $cdr (local.get $st))))))
        (local.set $q1 (call $as_quote (call $car (call $cdr (call $cdr (call $cdr (local.get $st)))))))
        (local.set $st (call $cdr (call $cdr (call $cdr (call $cdr (local.get $st))))))
        (local.set $st (call $do_linrec (local.get $st) (local.get $q1) (local.get $q2) (local.get $q3) (local.get $q4)))
        (return_call $joy_eval (local.get $st) (local.get $rest_prog))
      )
    )

    ;; 29: BINREC ([P] [T] [R1] [R2] binrec)
    (if (i32.eq (local.get $op) (i32.const 29))
      (then
        (local.set $q4 (call $as_quote (call $car (local.get $st))))
        (local.set $q3 (call $as_quote (call $car (call $cdr (local.get $st)))))
        (local.set $q2 (call $as_quote (call $car (call $cdr (call $cdr (local.get $st))))))
        (local.set $q1 (call $as_quote (call $car (call $cdr (call $cdr (call $cdr (local.get $st)))))))
        (local.set $st (call $cdr (call $cdr (call $cdr (call $cdr (local.get $st))))))
        (local.set $st (call $do_binrec (local.get $st) (local.get $q1) (local.get $q2) (local.get $q3) (local.get $q4)))
        (return_call $joy_eval (local.get $st) (local.get $rest_prog))
      )
    )

    ;; 30: MAP ([A] [F] map)
    (if (i32.eq (local.get $op) (i32.const 30))
      (then
        (local.set $q2 (call $as_quote (call $car (local.get $st)))) ;; F
        (local.set $q1 (call $as_quote (call $car (call $cdr (local.get $st))))) ;; list
        (local.set $st (call $cdr (call $cdr (local.get $st))))
        (local.set $acc (ref.null $ListCell))
        (block $md
          (loop $ml
            (br_if $md (ref.is_null (local.get $q1)))
            (local.set $sub_st (call $joy_eval (call $push (local.get $st) (call $car (local.get $q1))) (local.get $q2)))
            (local.set $acc (struct.new $ListCell (call $car (local.get $sub_st)) (local.get $acc)))
            (local.set $q1 (call $cdr (local.get $q1)))
            (br $ml)
          )
        )
        (return_call $joy_eval (call $push (local.get $st) (struct.new $QuoteVal (i32.const 4) (call $reverse_list (local.get $acc)))) (local.get $rest_prog))
      )
    )

    ;; 31: FILTER ([A] [P] filter)
    (if (i32.eq (local.get $op) (i32.const 31))
      (then
        (local.set $q2 (call $as_quote (call $car (local.get $st))))
        (local.set $q1 (call $as_quote (call $car (call $cdr (local.get $st)))))
        (local.set $st (call $cdr (call $cdr (local.get $st))))
        (local.set $acc (ref.null $ListCell))
        (block $fd
          (loop $fl
            (br_if $fd (ref.is_null (local.get $q1)))
            (local.set $a (call $car (local.get $q1)))
            (local.set $sub_st (call $joy_eval (call $push (local.get $st) (local.get $a)) (local.get $q2)))
            (if (call $as_bool (call $car (local.get $sub_st)))
              (then (local.set $acc (struct.new $ListCell (local.get $a) (local.get $acc))))
            )
            (local.set $q1 (call $cdr (local.get $q1)))
            (br $fl)
          )
        )
        (return_call $joy_eval (call $push (local.get $st) (struct.new $QuoteVal (i32.const 4) (call $reverse_list (local.get $acc)))) (local.get $rest_prog))
      )
    )

    ;; 32: FOLD ([A] v0 [F] fold)
    (if (i32.eq (local.get $op) (i32.const 32))
      (then
        (local.set $q2 (call $as_quote (call $car (local.get $st))))
        (local.set $a  (call $car (call $cdr (local.get $st))))
        (local.set $q1 (call $as_quote (call $car (call $cdr (call $cdr (local.get $st))))))
        (local.set $st (call $cdr (call $cdr (call $cdr (local.get $st)))))
        (local.set $st (call $push (local.get $st) (local.get $a)))
        (block $ld
          (loop $ll
            (br_if $ld (ref.is_null (local.get $q1)))
            (local.set $st (call $joy_eval (call $push (local.get $st) (call $car (local.get $q1))) (local.get $q2)))
            (local.set $q1 (call $cdr (local.get $q1)))
            (br $ll)
          )
        )
        (return_call $joy_eval (local.get $st) (local.get $rest_prog))
      )
    )

    ;; 33: SPLIT ([A] [P] split -> [true_list] [false_list]) (P receives [A_elem, captured_rest]!)
    (if (i32.eq (local.get $op) (i32.const 33))
      (then
        (local.set $q2 (call $as_quote (call $car (local.get $st))))
        (local.set $q1 (call $as_quote (call $car (call $cdr (local.get $st)))))
        (local.set $st (call $cdr (call $cdr (local.get $st))))
        (local.set $acc  (ref.null $ListCell))
        (local.set $acc2 (ref.null $ListCell))
        (block $sd
          (loop $sl
            (br_if $sd (ref.is_null (local.get $q1)))
            (local.set $a (call $car (local.get $q1)))
            (local.set $sub_st (call $joy_eval (call $push (local.get $st) (local.get $a)) (local.get $q2)))
            (if (call $as_bool (call $car (local.get $sub_st)))
              (then (local.set $acc  (struct.new $ListCell (local.get $a) (local.get $acc))))
              (else (local.set $acc2 (struct.new $ListCell (local.get $a) (local.get $acc2))))
            )
            (local.set $q1 (call $cdr (local.get $q1)))
            (br $sl)
          )
        )
        (local.set $st (call $push (local.get $st) (struct.new $QuoteVal (i32.const 4) (call $reverse_list (local.get $acc)))))
        (local.set $st (call $push (local.get $st) (struct.new $QuoteVal (i32.const 4) (call $reverse_list (local.get $acc2)))))
        (return_call $joy_eval (local.get $st) (local.get $rest_prog))
      )
    )

    (local.get $st)
  )

  ;; Deserialize a Joy quotation tree from linear memory.
  ;; Node table (12 bytes each): [kind (0=Int, 1=Bool, 2=Op, 3=Quote), val_or_start, len_for_quote]
  ;; Note: child nodes of a quote are listed sequentially in a separate flat index array!
  (func $build_quote (param $nodes_ptr i32) (param $idx_ptr i32) (param $start i32) (param $len i32) (result (ref null $ListCell))
    (local $cur (ref null $ListCell))
    (local $i i32)
    (local $nid i32)
    (local $np i32)
    (local $kind i32)
    (local $v i32)
    (local $ql i32)
    (local $val (ref $Val))

    (local.set $cur (ref.null $ListCell))
    (local.set $i (local.get $len))
    (block $done
      (loop $lp
        (br_if $done (i32.le_s (local.get $i) (i32.const 0)))
        (local.set $i (i32.sub (local.get $i) (i32.const 1)))
        (local.set $nid (i32.load (i32.add (local.get $idx_ptr) (i32.shl (i32.add (local.get $start) (local.get $i)) (i32.const 2)))))
        (local.set $np (i32.add (local.get $nodes_ptr) (i32.mul (local.get $nid) (i32.const 12))))
        (local.set $kind (i32.load (local.get $np)))
        (local.set $v  (i32.load (i32.add (local.get $np) (i32.const 4))))
        (local.set $ql (i32.load (i32.add (local.get $np) (i32.const 8))))

        (if (i32.eqz (local.get $kind))
          (then (local.set $val (struct.new $IntVal (i32.const 1) (i64.extend_i32_s (local.get $v)))))
          (else
            (if (i32.eq (local.get $kind) (i32.const 1))
              (then (local.set $val (struct.new $BoolVal (i32.const 2) (local.get $v))))
              (else
                (if (i32.eq (local.get $kind) (i32.const 2))
                  (then (local.set $val (struct.new $OpVal (i32.const 3) (local.get $v))))
                  (else (local.set $val (struct.new $QuoteVal (i32.const 4) (call $build_quote (local.get $nodes_ptr) (local.get $idx_ptr) (local.get $v) (local.get $ql)))))
                )
              )
            )
          )
        )
        (local.set $cur (struct.new $ListCell (local.get $val) (local.get $cur)))
        (br $lp)
      )
    )
    (local.get $cur)
  )

  (func $hash_stack (param $st (ref null $ListCell)) (result i64)
    (local $h i64)
    (local $v (ref $Val))
    (local $qv (ref $QuoteVal))
    (local.set $h (i64.const 14695981039346656037))
    (block $done
      (loop $lp
        (br_if $done (ref.is_null (local.get $st)))
        (local.set $v (call $car (local.get $st)))
        (block $not_q
          (block $is_q (result (ref $QuoteVal))
            (drop (br_on_cast $is_q (ref $Val) (ref $QuoteVal) (local.get $v)))
            (br $not_q)
          )
          (local.set $qv)
          (local.set $h (i64.xor (i64.mul (local.get $h) (i64.const 1099511628211))
            (call $hash_stack (struct.get $QuoteVal $head (local.get $qv)))))
          (local.set $st (call $cdr (local.get $st)))
          (br $lp)
        )
        (local.set $h (i64.xor (i64.mul (local.get $h) (i64.const 1099511628211)) (call $as_int (local.get $v))))
        (local.set $st (call $cdr (local.get $st)))
        (br $lp)
      )
    )
    (local.get $h)
  )

  (func (export "joy_run_program") (param $nodes_ptr i32) (param $idx_ptr i32) (param $root_start i32) (param $root_len i32) (param $out_top i32) (result i64)
    (local $prog (ref null $ListCell))
    (local $st (ref null $ListCell))
    (local $iv (ref $IntVal))
    (table.set $joy_tbl (i32.const 0) (ref.func $joy_eval))
    (local.set $prog (call $build_quote (local.get $nodes_ptr) (local.get $idx_ptr) (local.get $root_start) (local.get $root_len)))
    (local.set $st (call $joy_eval (ref.null $ListCell) (local.get $prog)))
    (if (i32.eqz (ref.is_null (local.get $st)))
      (then
        (block $not_int
          (block $is_int (result (ref $IntVal))
            (drop (br_on_cast $is_int (ref $Val) (ref $IntVal) (call $car (local.get $st))))
            (br $not_int)
          )
          (local.set $iv)
          (i64.store (local.get $out_top) (struct.get $IntVal $v (local.get $iv)))
        )
      )
    )
    (call $hash_stack (local.get $st))
  )
)
