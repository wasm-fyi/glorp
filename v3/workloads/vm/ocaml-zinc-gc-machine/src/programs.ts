import {
  BIN_ADD,
  BIN_EQ,
  BIN_LT,
  BIN_MOD,
  BIN_MUL,
  BIN_SUB,
  BIN_XOR,
  ZOP_ACCESS,
  ZOP_APPLY,
  ZOP_APPTERM,
  ZOP_BINOP,
  ZOP_BRANCH,
  ZOP_BRANCHIFNOT,
  ZOP_CLOSURE,
  ZOP_CLOSUREREC,
  ZOP_CONST,
  ZOP_DUP,
  ZOP_GETFIELD,
  ZOP_GRAB,
  ZOP_HALT,
  ZOP_MAKEBLOCK,
  ZOP_OFFSETCLOS,
  ZOP_POP,
  ZOP_PUSH,
  ZOP_PUSHRETADDR,
  ZOP_RETURN,
  ZOP_TAG_IS,
  ZincChunk,
} from "./zinc_bridge";

export function buildZincProgram(progId: i32, seed: i32, c: ZincChunk): void {
  c.reset();

  if (progId == 0) {
    // Program 0: Curried 3-argument combinator with partial application (GRAB) & over-application (RETURN)!
    // let f x y z = (x * y + z) ^ seed
    // let g = f 7          -> triggers GRAB partial closure!
    // let h = g 11         -> triggers GRAB partial closure!
    // let make_adder a = (fun b -> a + b)
    // ((make_adder (h 13)) 5) -> over-application!
    const jMain = c.emit(ZOP_BRANCH, 0);

    // f: RESTART(1) then GRAB(2) (total 3 args: x at stack[sp-1].. wait: args pushed right-to-left: z, y, x!)
    // Actually in APPLY nargs, stack has [arg_{n-1}, ..., arg_0] with arg_0 on top!
    //Wait: our RESTART pushes env[a-1..0] in reverse so arg0 is on top, then GRAB checks extra_args >= req!
    // Wait: in ZINC, GRAB(2) wants extra_args >= 2 (i.e. 3 args total).
    // Let's keep args on stack: top=x, next=y, next2=z!
    c.emit(ZOP_PUSHRETADDR, 0, 0); // RESTART at pcF - 1
    const pcF = c.len;
    c.emit(ZOP_GRAB, 2);
    // stack now has [z, y, x] (top=x: DUP 0, y: DUP 1, z: DUP 2)
    c.emit(ZOP_DUP, 1); c.emit(ZOP_PUSH);
    c.emit(ZOP_DUP, 1); c.emit(ZOP_BINOP, BIN_MUL); // x * y
    c.emit(ZOP_PUSH);
    c.emit(ZOP_DUP, 3); // z
    // Note: BINOP pops rhs from stack, lhs from accu: accu=z, rhs=pop()=(x*y) -> z + x*y!
    c.emit(ZOP_BINOP, BIN_ADD);
    c.emit(ZOP_PUSH);
    c.emit(ZOP_CONST, seed);
    c.emit(ZOP_BINOP, BIN_XOR);
    c.emit(ZOP_RETURN, 3); // pops 3 args!

    // make_adder(a) -> returns closure(b -> a + b)
    const pcAdder = c.len;
    c.emit(ZOP_DUP, 0); // a
    const cBody = c.emit(ZOP_CLOSURE, 0, 1);
    c.emit(ZOP_RETURN, 1);
    const pcAddBody = c.len;
    c.patchA(cBody, pcAddBody);
    // env[0] = a, stack top = b
    c.emit(ZOP_DUP, 0); c.emit(ZOP_PUSH);
    c.emit(ZOP_ACCESS, 0);
    c.emit(ZOP_BINOP, BIN_ADD);
    c.emit(ZOP_RETURN, 1);

    c.patchA(jMain, c.len);
    // g = f 7 (1 arg -> partial closure via GRAB!)
    c.emit(ZOP_CONST, 7); c.emit(ZOP_PUSH);
    c.emit(ZOP_CLOSURE, pcF, 0);
    c.emit(ZOP_APPLY, 1);
    c.emit(ZOP_PUSH); // save g

    // h = g 11 (1 arg -> partial closure via GRAB!)
    c.emit(ZOP_CONST, 11); c.emit(ZOP_PUSH);
    c.emit(ZOP_DUP, 1); // g
    c.emit(ZOP_APPLY, 1);
    c.emit(ZOP_PUSH); // save h

    // res1 = h 13 (completes 3rd arg!)
    c.emit(ZOP_CONST, 13); c.emit(ZOP_PUSH);
    c.emit(ZOP_DUP, 1); // h
    c.emit(ZOP_APPLY, 1);
    c.emit(ZOP_PUSH); // save res1

    // Now test curried OVER-APPLICATION: ((make_adder res1) 42) in a single APPLY 2!
    c.emit(ZOP_CONST, 42); c.emit(ZOP_PUSH); // 2nd arg (deep)
    c.emit(ZOP_DUP, 1); c.emit(ZOP_PUSH);    // 1st arg = res1 (top)
    c.emit(ZOP_CLOSURE, pcAdder, 0);
    c.emit(ZOP_APPLY, 2); // make_adder returns closure while extra_args=1 -> over-app RETURN tail-calls!
    c.emit(ZOP_POP, 3);
    c.emit(ZOP_HALT);
  } else if (progId == 1) {
    // Program 1: Tail-recursive ZINC APPTERM list builder + map/fold over WasmGC $z_block cons cells!
    // Block tag 0 = Nil, Block tag 1 = Cons(hd, tl)
    const jMain = c.emit(ZOP_BRANCH, 0);

    // build_list(n, acc) using APPTERM 2, 4!
    c.emit(ZOP_PUSHRETADDR, 0, 0);
    const pcBuild = c.len;
    c.emit(ZOP_GRAB, 1);
    c.emit(ZOP_CONST, 0); c.emit(ZOP_PUSH);
    c.emit(ZOP_DUP, 1); // n
    c.emit(ZOP_BINOP, BIN_EQ); // n == 0?
    const jNotZero = c.emit(ZOP_BRANCHIFNOT, 0);
    c.emit(ZOP_DUP, 1); // acc
    c.emit(ZOP_RETURN, 2);

    c.patchA(jNotZero, c.len);
    // new_acc = Cons((n * 3 + seed) & 0xff, acc)
    c.emit(ZOP_DUP, 1); c.emit(ZOP_PUSH); // push acc as field 1
    c.emit(ZOP_CONST, seed); c.emit(ZOP_PUSH);
    c.emit(ZOP_CONST, 3); c.emit(ZOP_PUSH);
    c.emit(ZOP_DUP, 2); // n
    c.emit(ZOP_BINOP, BIN_MUL);
    c.emit(ZOP_BINOP, BIN_ADD); // field 0
    c.emit(ZOP_MAKEBLOCK, 1, 2);
    c.emit(ZOP_PUSH); // new_acc

    // n - 1 (stack: [acc(DUP2), n(DUP1), new_acc(DUP0)])
    c.emit(ZOP_CONST, 1); c.emit(ZOP_PUSH);
    c.emit(ZOP_DUP, 2); // n
    c.emit(ZOP_BINOP, BIN_SUB);
    c.emit(ZOP_PUSH); // n - 1

    c.emit(ZOP_OFFSETCLOS, 0);
    c.emit(ZOP_APPTERM, 2, 4);

    // fold_list(xs, acc) using APPTERM!
    c.emit(ZOP_PUSHRETADDR, 0, 0);
    const pcFold = c.len;
    c.emit(ZOP_GRAB, 1);
    c.emit(ZOP_DUP, 0); // xs
    c.emit(ZOP_TAG_IS, 1); // Cons?
    const jIsNil = c.emit(ZOP_BRANCHIFNOT, 0);
    c.emit(ZOP_DUP, 0); c.emit(ZOP_GETFIELD, 1); c.emit(ZOP_PUSH); // push tl (slot +1)
    c.emit(ZOP_DUP, 1); c.emit(ZOP_GETFIELD, 0); c.emit(ZOP_PUSH); // push hd (slot +2)
    // Now stack = [old_acc(DUP3), old_xs(DUP2), tl(DUP1), hd(DUP0)]
    c.emit(ZOP_DUP, 0); c.emit(ZOP_PUSH); // rhs=hd
    c.emit(ZOP_DUP, 4); // lhs=old_acc
    c.emit(ZOP_BINOP, BIN_ADD);
    c.emit(ZOP_PUSH); // sum
    c.emit(ZOP_DUP, 1); // hd
    c.emit(ZOP_BINOP, BIN_XOR);
    c.emit(ZOP_PUSH); // new_acc -> stack = [old_acc, old_xs, tl, hd, new_acc]
    c.emit(ZOP_DUP, 2); c.emit(ZOP_PUSH); // new_xs = tl -> stack = [old_acc, old_xs, tl, hd, new_acc, tl]
    c.emit(ZOP_OFFSETCLOS, 0);
    c.emit(ZOP_APPTERM, 2, 6);

    c.patchA(jIsNil, c.len);
    c.emit(ZOP_DUP, 1); // acc
    c.emit(ZOP_RETURN, 2);

    c.patchA(jMain, c.len);
    // Nil block
    c.emit(ZOP_MAKEBLOCK, 0, 0);
    c.emit(ZOP_PUSH); // acc = Nil
    c.emit(ZOP_CONST, 40);
    c.emit(ZOP_PUSH); // n = 40
    c.emit(ZOP_CLOSUREREC, pcBuild, 0);
    c.emit(ZOP_POP, 1); // pop self pushed by CLOSUREREC
    c.emit(ZOP_APPLY, 2);
    c.emit(ZOP_PUSH); // built list

    c.emit(ZOP_CONST, seed);
    c.emit(ZOP_PUSH); // fold init acc
    c.emit(ZOP_DUP, 1); // list
    c.emit(ZOP_PUSH);
    c.emit(ZOP_CLOSUREREC, pcFold, 0);
    c.emit(ZOP_POP, 1);
    c.emit(ZOP_APPLY, 2);
    c.emit(ZOP_POP, 1);
    c.emit(ZOP_HALT);
  } else if (progId == 2) {
    // Program 2: Mutual Recursion via CLOSUREREC + OFFSETCLOSURE (even/odd state machine)
    const jMain = c.emit(ZOP_BRANCH, 0);

    // even(n): if n==0 -> 1 else odd(n-1) via APPTERM!
    const pcEven = c.len;
    c.emit(ZOP_CONST, 0); c.emit(ZOP_PUSH);
    c.emit(ZOP_DUP, 1);
    c.emit(ZOP_BINOP, BIN_EQ);
    const jNotE = c.emit(ZOP_BRANCHIFNOT, 0);
    c.emit(ZOP_CONST, 1);
    c.emit(ZOP_RETURN, 1);
    c.patchA(jNotE, c.len);
    c.emit(ZOP_CONST, 1); c.emit(ZOP_PUSH);
    c.emit(ZOP_DUP, 1);
    c.emit(ZOP_BINOP, BIN_SUB);
    c.emit(ZOP_PUSH);
    c.emit(ZOP_OFFSETCLOS, 1); // odd!
    c.emit(ZOP_APPTERM, 1, 2);

    // odd(n): if n==0 -> 0 else even(n-1) via APPTERM!
    const pcOdd = c.len;
    c.emit(ZOP_CONST, 0); c.emit(ZOP_PUSH);
    c.emit(ZOP_DUP, 1);
    c.emit(ZOP_BINOP, BIN_EQ);
    const jNotO = c.emit(ZOP_BRANCHIFNOT, 0);
    c.emit(ZOP_CONST, 0);
    c.emit(ZOP_RETURN, 1);
    c.patchA(jNotO, c.len);
    c.emit(ZOP_CONST, 1); c.emit(ZOP_PUSH);
    c.emit(ZOP_DUP, 1);
    c.emit(ZOP_BINOP, BIN_SUB);
    c.emit(ZOP_PUSH);
    c.emit(ZOP_OFFSETCLOS, 0); // even!
    c.emit(ZOP_APPTERM, 1, 2);

    c.patchA(jMain, c.len);
    c.emit(ZOP_CLOSUREREC, pcEven, pcOdd + 1);
    // stack now has [odd, even] (even on top)
    // Tail-recursive loop_fn(i, acc, even_fn) via CLOSUREREC!
    const jRunLoop = c.emit(ZOP_BRANCH, 0);
    c.emit(ZOP_PUSHRETADDR, 0, 0);
    const pcLoop = c.len;
    c.emit(ZOP_GRAB, 2);
    // env[0]=self; stack=[even_fn(DUP2), acc(DUP1), i(DUP0)]
    c.emit(ZOP_CONST, 30); c.emit(ZOP_PUSH);
    c.emit(ZOP_DUP, 1); // i
    c.emit(ZOP_BINOP, BIN_LT);
    const jDone = c.emit(ZOP_BRANCHIFNOT, 0);
    // call even_fn(i + (seed & 7))
    c.emit(ZOP_CONST, seed & 7); c.emit(ZOP_PUSH);
    c.emit(ZOP_DUP, 1); // i
    c.emit(ZOP_BINOP, BIN_ADD);
    c.emit(ZOP_PUSH);
    c.emit(ZOP_DUP, 3); // even_fn (stack: [even_fn, acc, i, arg])
    c.emit(ZOP_APPLY, 1);
    c.emit(ZOP_PUSH); // [even_fn(DUP3), acc(DUP2), i(DUP1), res(DUP0)]
    c.emit(ZOP_DUP, 1); // i
    c.emit(ZOP_BINOP, BIN_ADD); // res + i
    c.emit(ZOP_PUSH); // [even_fn, acc, i, res+i]
    c.emit(ZOP_CONST, 3); c.emit(ZOP_PUSH);
    c.emit(ZOP_DUP, 3); // acc
    c.emit(ZOP_BINOP, BIN_MUL);
    c.emit(ZOP_BINOP, BIN_XOR); // new_acc (pops res+i) -> stack=[even_fn, acc, i]
    c.emit(ZOP_PUSH); // [even_fn(DUP3), acc(DUP2), i(DUP1), new_acc(DUP0)]
    c.emit(ZOP_CONST, 1); c.emit(ZOP_PUSH);
    c.emit(ZOP_DUP, 2); // i
    c.emit(ZOP_BINOP, BIN_ADD); // new_i
    c.emit(ZOP_PUSH); // [even_fn(DUP4), acc(DUP3), i(DUP2), new_acc(DUP1), new_i(DUP0)]
    // Push args for APPTERM 3: even_fn, new_acc, new_i (top=new_i)
    c.emit(ZOP_DUP, 4); c.emit(ZOP_PUSH); // even_fn
    c.emit(ZOP_DUP, 2); c.emit(ZOP_PUSH); // new_acc
    c.emit(ZOP_DUP, 2); c.emit(ZOP_PUSH); // new_i
    c.emit(ZOP_OFFSETCLOS, 0);
    c.emit(ZOP_APPTERM, 3, 8);

    c.patchA(jDone, c.len);
    c.emit(ZOP_DUP, 1); // acc
    c.emit(ZOP_RETURN, 3);

    c.patchA(jRunLoop, c.len);
    // stack = [odd, even]; push acc=0, i=1, call loop_fn(even, 0, 1)
    c.emit(ZOP_CONST, 0); c.emit(ZOP_PUSH); // acc
    c.emit(ZOP_CONST, 1); c.emit(ZOP_PUSH); // i
    c.emit(ZOP_CLOSUREREC, pcLoop, 0);
    c.emit(ZOP_POP, 1); // pop self
    c.emit(ZOP_APPLY, 3);
    c.emit(ZOP_POP, 1); // pop odd
    c.emit(ZOP_HALT);
  } else {
    // Program 3: Algebraic Data Type Binary Tree (Leaf=tag 0, Node=tag 1) build + fold!
    const jMain = c.emit(ZOP_BRANCH, 0);

    // make_tree(depth, val): if depth <= 0 -> Leaf(val) else Node(val, make_tree(d-1, v*2+1), make_tree(d-1, v*2+2))
    c.emit(ZOP_PUSHRETADDR, 0, 0);
    const pcMake = c.len;
    c.emit(ZOP_GRAB, 1);
    c.emit(ZOP_CONST, 1); c.emit(ZOP_PUSH);
    c.emit(ZOP_DUP, 1); // depth
    c.emit(ZOP_BINOP, BIN_LT);
    const jRec = c.emit(ZOP_BRANCHIFNOT, 0);
    // Leaf(val)
    c.emit(ZOP_DUP, 1); // val
    c.emit(ZOP_MAKEBLOCK, 0, 1);
    c.emit(ZOP_RETURN, 2);

    c.patchA(jRec, c.len);
    // left = make_tree(depth-1, val*2+1)
    c.emit(ZOP_CONST, 1); c.emit(ZOP_PUSH);
    c.emit(ZOP_CONST, 2); c.emit(ZOP_PUSH);
    c.emit(ZOP_DUP, 3); // val
    c.emit(ZOP_BINOP, BIN_MUL);
    c.emit(ZOP_BINOP, BIN_ADD);
    c.emit(ZOP_PUSH); // v*2+1
    c.emit(ZOP_CONST, 1); c.emit(ZOP_PUSH);
    c.emit(ZOP_DUP, 2); // depth
    c.emit(ZOP_BINOP, BIN_SUB);
    c.emit(ZOP_PUSH); // depth-1
    c.emit(ZOP_OFFSETCLOS, 0);
    c.emit(ZOP_APPLY, 2);
    c.emit(ZOP_PUSH); // save left (stack: [val, depth, left])

    // right = make_tree(depth-1, val*2+2)
    c.emit(ZOP_CONST, 2); c.emit(ZOP_PUSH);
    c.emit(ZOP_CONST, 2); c.emit(ZOP_PUSH);
    c.emit(ZOP_DUP, 4); // val
    c.emit(ZOP_BINOP, BIN_MUL);
    c.emit(ZOP_BINOP, BIN_ADD);
    c.emit(ZOP_PUSH);
    c.emit(ZOP_CONST, 1); c.emit(ZOP_PUSH);
    c.emit(ZOP_DUP, 3); // depth
    c.emit(ZOP_BINOP, BIN_SUB);
    c.emit(ZOP_PUSH);
    c.emit(ZOP_OFFSETCLOS, 0);
    c.emit(ZOP_APPLY, 2);
    c.emit(ZOP_PUSH); // save right (stack: [val, depth, left, right])

    // Node(val, left, right) -> MAKEBLOCK 1, 3 (accu=val, stack top=left, next=right)
    //Wait: MAKEBLOCK pops 1..nf-1 from stack, so push right, push left, accu=val!
    c.emit(ZOP_DUP, 1); c.emit(ZOP_PUSH); // left (on top)
    c.emit(ZOP_DUP, 4); // val -> accu
    c.emit(ZOP_MAKEBLOCK, 1, 3);
    c.emit(ZOP_POP, 1); // pop original left
    // Actually stack was [val, depth, left, right], then pushed left -> [val, depth, left, right, left].
    // MAKEBLOCK 3 pops 2 (left, right) -> leaves [val, depth, left]! So POP 1 leaves [val, depth]!
    c.emit(ZOP_RETURN, 2);

    // fold_tree(node): if tag==0 -> getfield(0) else getfield(0) ^ (fold(left)*3 + fold(right)*5)
    const pcFold = c.len;
    c.emit(ZOP_DUP, 0);
    c.emit(ZOP_TAG_IS, 1);
    const jLeaf = c.emit(ZOP_BRANCHIFNOT, 0);
    // Node
    c.emit(ZOP_DUP, 0); c.emit(ZOP_GETFIELD, 1); c.emit(ZOP_PUSH); // left
    c.emit(ZOP_OFFSETCLOS, 0);
    c.emit(ZOP_APPLY, 1);
    c.emit(ZOP_PUSH); // lval (stack: [node, lval])
    c.emit(ZOP_DUP, 1); c.emit(ZOP_GETFIELD, 2); c.emit(ZOP_PUSH); // right
    c.emit(ZOP_OFFSETCLOS, 0);
    c.emit(ZOP_APPLY, 1);
    c.emit(ZOP_PUSH); // rval (stack: [node, lval, rval])
    c.emit(ZOP_CONST, 5); c.emit(ZOP_BINOP, BIN_MUL); // rval*5? Wait: pops rhs=rval, accu=5 -> 5*rval!
    c.emit(ZOP_PUSH); // [node, lval, 5*rval]
    c.emit(ZOP_CONST, 3); c.emit(ZOP_PUSH);
    c.emit(ZOP_DUP, 2); // lval
    c.emit(ZOP_BINOP, BIN_MUL); // lval*3
    c.emit(ZOP_BINOP, BIN_ADD); // lval*3 + rval*5 (pops 5*rval!) -> stack=[node, lval]
    c.emit(ZOP_PUSH); // [node, lval, sum]
    c.emit(ZOP_DUP, 2); c.emit(ZOP_GETFIELD, 0); // node.val
    c.emit(ZOP_BINOP, BIN_XOR); // pops sum -> stack=[node, lval]
    c.emit(ZOP_POP, 1); // pop lval -> stack=[node]
    c.emit(ZOP_RETURN, 1);

    c.patchA(jLeaf, c.len);
    c.emit(ZOP_DUP, 0); c.emit(ZOP_GETFIELD, 0);
    c.emit(ZOP_RETURN, 1);

    c.patchA(jMain, c.len);
    c.emit(ZOP_CONST, (seed & 31) + 1); c.emit(ZOP_PUSH); // val
    c.emit(ZOP_CONST, 5); c.emit(ZOP_PUSH); // depth = 5 (63 nodes)
    c.emit(ZOP_CLOSUREREC, pcMake, 0);
    c.emit(ZOP_POP, 1);
    c.emit(ZOP_APPLY, 2);
    c.emit(ZOP_PUSH); // tree root
    c.emit(ZOP_CLOSUREREC, pcFold, 0);
    c.emit(ZOP_POP, 1);
    c.emit(ZOP_APPLY, 1);
    c.emit(ZOP_HALT);
  }
}
