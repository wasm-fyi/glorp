use smallvec::SmallVec;

use crate::bytecode::*;

struct CodeBuilder {
    code: Vec<u32>,
    consts: Vec<SqConst>,
}

impl CodeBuilder {
    fn new() -> Self {
        Self {
            code: Vec::new(),
            consts: Vec::new(),
        }
    }

    fn k_str(&mut self, s: &str) -> u16 {
        for (i, c) in self.consts.iter().enumerate() {
            if let SqConst::Str(existing) = c {
                if existing == s {
                    return i as u16;
                }
            }
        }
        let idx = self.consts.len() as u16;
        self.consts.push(SqConst::Str(s.to_string()));
        idx
    }

    fn k_int(&mut self, v: i32) -> u16 {
        let idx = self.consts.len() as u16;
        self.consts.push(SqConst::Int(v));
        idx
    }

    fn k_float(&mut self, v: f64) -> u16 {
        let idx = self.consts.len() as u16;
        self.consts.push(SqConst::Float(v));
        idx
    }

    fn emit(&mut self, w: u32) -> usize {
        let pos = self.code.len();
        self.code.push(w);
        pos
    }

    fn pos(&self) -> usize {
        self.code.len()
    }

    fn patch_s16(&mut self, insn_pos: usize, target_pos: usize) {
        // After fetching insn at insn_pos, pc is insn_pos + 1.
        let rel = (target_pos as isize) - ((insn_pos + 1) as isize);
        let op = (self.code[insn_pos] & 0xff) as u8;
        let a0 = ((self.code[insn_pos] >> 8) & 0xff) as u8;
        self.code[insn_pos] = insn_as16(op, a0, rel as i16);
    }

    fn finish(self, name: &'static str, nparams: u8, nregs: u8, upvals: SmallVec<[UpvalDesc; 8]>) -> SqProto {
        SqProto {
            name,
            nparams,
            nregs,
            consts: self.consts,
            upvals,
            code: self.code,
        }
    }
}

/// Builds the full Squirrel bytecode program suite (all protos + main entry proto 0).
pub fn build_squirrel_protos() -> Vec<SqProto> {
    let mut protos: Vec<SqProto> = Vec::new();

    // Reserve proto 0 for main; we'll replace it after building sub-protos 1..=6.
    protos.push(SqProto {
        name: "main",
        nparams: 0,
        nregs: 32,
        consts: Vec::new(),
        upvals: SmallVec::new(),
        code: Vec::new(),
    });

    // Proto 1: Vec2::_add(self, other) -> new Vec2 instance with summed x, y
    // r0 = self, r1 = other, r2..r9 = temps
    let mut p1 = CodeBuilder::new();
    let kx = p1.k_str("x");
    let ky = p1.k_str("y");
    let k_cls = p1.k_str("Vec2");
    p1.emit(insn_au16(OP_LOADK, 2, kx));
    p1.emit(insn_au16(OP_LOADK, 3, ky));
    p1.emit(insn_abc(OP_GET, 4, 0, 2)); // r4 = self.x
    p1.emit(insn_abc(OP_GET, 5, 1, 2)); // r5 = other.x
    p1.emit(insn_abc(OP_ADD, 4, 4, 5)); // r4 = self.x + other.x
    p1.emit(insn_abc(OP_GET, 5, 0, 3)); // r5 = self.y
    p1.emit(insn_abc(OP_GET, 6, 1, 3)); // r6 = other.y
    p1.emit(insn_abc(OP_ADD, 5, 5, 6)); // r5 = self.y + other.y
    p1.emit(insn_abc(OP_LOADROOT, 6, 0, 0));
    p1.emit(insn_au16(OP_LOADK, 7, k_cls));
    p1.emit(insn_abc(OP_GET, 6, 6, 7)); // r6 = root["Vec2"]
    p1.emit(insn_abc(OP_INSTANTIATE, 7, 6, 0)); // r7 = new Vec2
    p1.emit(insn_abc(OP_SET, 7, 2, 4));
    p1.emit(insn_abc(OP_SET, 7, 3, 5));
    p1.emit(insn_abc(OP_RETURN, 7, 0, 0));
    protos.push(p1.finish("Vec2::_add", 2, 10, SmallVec::new()));

    // Proto 2: Actor::damage(self, amt) -> self.hp = self.hp - amt; return self.hp * self.armor
    // r0 = self, r1 = amt
    let mut p2 = CodeBuilder::new();
    let khp = p2.k_str("hp");
    let karmor = p2.k_str("armor");
    p2.emit(insn_au16(OP_LOADK, 2, khp));
    p2.emit(insn_au16(OP_LOADK, 3, karmor));
    p2.emit(insn_abc(OP_GET, 4, 0, 2)); // r4 = self.hp
    p2.emit(insn_abc(OP_SUB, 4, 4, 1)); // r4 = hp - amt
    p2.emit(insn_abc(OP_SET, 0, 2, 4)); // self.hp = r4
    p2.emit(insn_abc(OP_GET, 5, 0, 3)); // r5 = self.armor (delegate/class chain lookup!)
    p2.emit(insn_abc(OP_MUL, 4, 4, 5)); // r4 = hp * armor
    p2.emit(insn_abc(OP_RETURN, 4, 0, 0));
    protos.push(p2.finish("Actor::damage", 2, 8, SmallVec::new()));

    // Proto 3: Generator 1 - Fibonacci + PRNG sequence generator(count)
    // r0 = count, r1 = a, r2 = b, r3 = i, r4 = tmp, r5 = step, r6 = cond, r7 = send_val
    let mut p3 = CodeBuilder::new();
    p3.emit(insn_as16(OP_LOADINT, 1, 1)); // a = 1
    p3.emit(insn_as16(OP_LOADINT, 2, 1)); // b = 1
    p3.emit(insn_as16(OP_LOADINT, 3, 0)); // i = 0
    p3.emit(insn_as16(OP_LOADINT, 5, 1)); // const 1
    p3.emit(insn_as16(OP_LOADINT, 7, 0)); // send_val = 0
    let loop_hdr = p3.pos();
    p3.emit(insn_abc(OP_LT, 6, 3, 0)); // i < count
    let jz_exit = p3.emit(insn_as16(OP_JZ, 6, 0));
    // yield (a ^ send_val), store resumed send_val into r7
    p3.emit(insn_abc(OP_BXOR, 4, 1, 7));
    p3.emit(insn_abc(OP_YIELD, 4, 7, 0));
    // next fib: tmp = (a + b) & 0xffff; a = b; b = tmp + (r7 & 7)
    p3.emit(insn_abc(OP_ADD, 4, 1, 2));
    p3.emit(insn_as16(OP_LOADINT, 6, 0x7fff));
    p3.emit(insn_abc(OP_BAND, 4, 4, 6));
    p3.emit(insn_abc(OP_MOVE, 1, 2, 0));
    p3.emit(insn_as16(OP_LOADINT, 6, 7));
    p3.emit(insn_abc(OP_BAND, 6, 7, 6));
    p3.emit(insn_abc(OP_ADD, 2, 4, 6));
    p3.emit(insn_abc(OP_ADD, 3, 3, 5));
    let jmp_back = p3.emit(insn_as16(OP_JMP, 0, 0));
    p3.patch_s16(jmp_back, loop_hdr);
    let after_loop = p3.pos();
    p3.patch_s16(jz_exit, after_loop);
    p3.emit(insn_abc(OP_RETURN, 2, 0, 0));
    protos.push(p3.finish("gen_fib_stream", 1, 10, SmallVec::new()));

    // Proto 4: Generator 2 - AI patrol waypoint coroutine(n)
    // r0 = n, r1 = state, r2 = i, r3 = one, r4 = mul_k, r5 = xor_k, r6 = cond, r7 = in_val
    let mut p4 = CodeBuilder::new();
    p4.emit(insn_as16(OP_LOADINT, 1, 17));
    p4.emit(insn_as16(OP_LOADINT, 2, 0));
    p4.emit(insn_as16(OP_LOADINT, 3, 1));
    p4.emit(insn_as16(OP_LOADINT, 4, 13));
    p4.emit(insn_as16(OP_LOADINT, 5, 0x5a3));
    let lp4 = p4.pos();
    p4.emit(insn_abc(OP_LT, 6, 2, 0));
    let jz4 = p4.emit(insn_as16(OP_JZ, 6, 0));
    p4.emit(insn_abc(OP_MUL, 1, 1, 4));
    p4.emit(insn_abc(OP_BXOR, 1, 1, 5));
    p4.emit(insn_as16(OP_LOADINT, 6, 0x3fff));
    p4.emit(insn_abc(OP_BAND, 1, 1, 6));
    p4.emit(insn_abc(OP_YIELD, 1, 7, 0));
    p4.emit(insn_abc(OP_ADD, 1, 1, 7));
    p4.emit(insn_abc(OP_ADD, 2, 2, 3));
    let jb4 = p4.emit(insn_as16(OP_JMP, 0, 0));
    p4.patch_s16(jb4, lp4);
    let end4 = p4.pos();
    p4.patch_s16(jz4, end4);
    p4.emit(insn_abc(OP_RETURN, 1, 0, 0));
    protos.push(p4.finish("gen_patrol_ai", 1, 10, SmallVec::new()));

    // Proto 5: Tail-recursive accumulator with upvalue multiplier
    // upval[0] = bias
    // r0 = n, r1 = acc, r2 = zero, r3 = one, r4 = cond, r5 = callee, r6 = next_n, r7 = next_acc, r8 = bias
    let mut p5 = CodeBuilder::new();
    p5.emit(insn_as16(OP_LOADINT, 2, 0));
    p5.emit(insn_as16(OP_LOADINT, 3, 1));
    p5.emit(insn_abc(OP_LE, 4, 0, 2)); // n <= 0
    let jz5 = p5.emit(insn_as16(OP_JZ, 4, 0));
    p5.emit(insn_abc(OP_RETURN, 1, 0, 0));
    let rec_pos = p5.pos();
    p5.patch_s16(jz5, rec_pos);
    p5.emit(insn_abc(OP_GETUPVAL, 8, 0, 0)); // r8 = bias
    p5.emit(insn_abc(OP_SUB, 6, 0, 3));      // r6 = n - 1
    p5.emit(insn_abc(OP_ADD, 7, 1, 0));      // r7 = acc + n
    p5.emit(insn_abc(OP_BXOR, 7, 7, 8));     // r7 ^= bias
    p5.emit(insn_as16(OP_LOADINT, 4, 0x7fff));
    p5.emit(insn_abc(OP_BAND, 7, 7, 4));
    // Self-tailcall via root["tail_acc"]
    let k_tail = p5.k_str("tail_acc");
    p5.emit(insn_abc(OP_LOADROOT, 4, 0, 0));
    p5.emit(insn_au16(OP_LOADK, 5, k_tail));
    p5.emit(insn_abc(OP_GET, 5, 4, 5));      // r5 = closure
    p5.emit(insn_abc(OP_TAILCALL, 0, 5, 2)); // args in r6, r7 -> tailcall!
    let mut up5 = SmallVec::new();
    up5.push(UpvalDesc { is_local: true, index: 1 });
    protos.push(p5.finish("tail_acc", 2, 10, up5));

    // Proto 6: Make tail_acc closure capturing bias from r0
    // r0 = bias_in, r1 = local bias (captured as r1), r2 = closure
    let mut p6 = CodeBuilder::new();
    p6.emit(insn_abc(OP_MOVE, 1, 0, 0));
    p6.emit(insn_au16(OP_CLOSURE, 2, 5));
    p6.emit(insn_abc(OP_RETURN, 2, 0, 0));
    protos.push(p6.finish("make_tail_acc", 1, 4, SmallVec::new()));

    // Now build Proto 0 (main orchestrator) exercising all subsystems!
    let mut m = CodeBuilder::new();
    let k_vec2 = m.k_str("Vec2");
    let k_x = m.k_str("x");
    let k_y = m.k_str("y");
    let k_add = m.k_str("_add");
    let k_hp = m.k_str("hp");
    let k_armor = m.k_str("armor");
    let k_dmg = m.k_str("damage");
    let k_tail = m.k_str("tail_acc");
    let k_seed = m.k_int(0x1357);
    let k_scale = m.k_float(2.5);

    // 0) Exercise Float const + OP_LOADBOOL
    m.emit(insn_as16(OP_LOADBOOL, 1, 1));
    m.emit(insn_au16(OP_LOADK, 2, k_scale));
    m.emit(insn_as16(OP_LOADINT, 3, 4));
    m.emit(insn_abc(OP_MUL, 4, 2, 3)); // 2.5 * 4 = 10.0

    // 1) Define Vec2 class with _add metamethod & store in root["Vec2"]
    m.emit(insn_abc(OP_LOADROOT, 1, 0, 0)); // r1 = root
    m.emit(insn_abc(OP_LOADNULLS, 2, 1, 0)); // r2 = null
    m.emit(insn_abc(OP_NEWCLASS, 3, 2, 0)); // r3 = Vec2 class
    m.emit(insn_au16(OP_LOADK, 4, k_add));
    m.emit(insn_au16(OP_CLOSURE, 5, 1)); // Vec2::_add
    m.emit(insn_abc(OP_NEWSLOT, 3, 4, 5));
    m.emit(insn_au16(OP_LOADK, 4, k_vec2));
    m.emit(insn_abc(OP_NEWSLOT, 1, 4, 3)); // root["Vec2"] = r3

    // Instantiate v1(3, 4), v2(7, 9), compute v3 = v1 + v2 (metamethod!), accumulate checksum in r20
    m.emit(insn_au16(OP_LOADK, 6, k_x));
    m.emit(insn_au16(OP_LOADK, 7, k_y));
    m.emit(insn_abc(OP_INSTANTIATE, 8, 3, 0)); // v1
    m.emit(insn_as16(OP_LOADINT, 10, 3));
    m.emit(insn_as16(OP_LOADINT, 11, 4));
    m.emit(insn_abc(OP_SET, 8, 6, 10));
    m.emit(insn_abc(OP_SET, 8, 7, 11));

    m.emit(insn_abc(OP_INSTANTIATE, 9, 3, 0)); // v2
    m.emit(insn_as16(OP_LOADINT, 10, 7));
    m.emit(insn_as16(OP_LOADINT, 11, 9));
    m.emit(insn_abc(OP_SET, 9, 6, 10));
    m.emit(insn_abc(OP_SET, 9, 7, 11));

    m.emit(insn_abc(OP_ADD, 12, 8, 9)); // v3 = v1 + v2 via _add!
    m.emit(insn_abc(OP_GET, 13, 12, 6)); // v3.x
    m.emit(insn_abc(OP_GET, 14, 12, 7)); // v3.y
    m.emit(insn_abc(OP_ADD, 20, 13, 14)); // r20 = acc

    // 2) Class inheritance + table delegate chain
    // Actor -> Enemy -> Boss
    m.emit(insn_abc(OP_NEWCLASS, 3, 2, 0)); // r3 = Actor
    m.emit(insn_au16(OP_LOADK, 4, k_armor));
    m.emit(insn_as16(OP_LOADINT, 5, 3));
    m.emit(insn_abc(OP_NEWSLOT, 3, 4, 5));
    m.emit(insn_au16(OP_LOADK, 4, k_dmg));
    m.emit(insn_au16(OP_CLOSURE, 5, 2)); // Actor::damage
    m.emit(insn_abc(OP_NEWSLOT, 3, 4, 5));

    m.emit(insn_abc(OP_NEWCLASS, 8, 3, 0)); // r8 = Enemy(Actor)
    m.emit(insn_abc(OP_NEWCLASS, 9, 8, 0)); // r9 = Boss(Enemy)
    m.emit(insn_abc(OP_INSTANTIATE, 10, 9, 0)); // r10 = boss instance
    m.emit(insn_au16(OP_LOADK, 4, k_hp));
    m.emit(insn_as16(OP_LOADINT, 5, 100));
    m.emit(insn_abc(OP_SET, 10, 4, 5));
    // Call boss.damage(27)
    m.emit(insn_au16(OP_LOADK, 4, k_dmg));
    m.emit(insn_abc(OP_GET, 11, 10, 4)); // r11 = Actor::damage closure via 2-hop base chain
    m.emit(insn_abc(OP_MOVE, 12, 10, 0)); // arg0 = boss
    m.emit(insn_as16(OP_LOADINT, 13, 27)); // arg1 = 27
    m.emit(insn_abc(OP_CALL, 14, 11, 2)); // r14 = (100-27)*3 = 219
    m.emit(insn_abc(OP_ADD, 20, 20, 14));

    // Table delegate chain: tbl_base -> tbl_mid -> tbl_leaf
    m.emit(insn_abc(OP_NEWTABLE, 11, 0, 0));
    m.emit(insn_abc(OP_NEWTABLE, 12, 0, 0));
    m.emit(insn_abc(OP_NEWTABLE, 13, 0, 0));
    m.emit(insn_abc(OP_SETDELEGATE, 12, 11, 0)); // mid.delegate = base
    m.emit(insn_abc(OP_SETDELEGATE, 13, 12, 0)); // leaf.delegate = mid
    m.emit(insn_as16(OP_LOADINT, 4, 42));
    m.emit(insn_as16(OP_LOADINT, 5, 9001));
    m.emit(insn_abc(OP_NEWSLOT, 11, 4, 5)); // base[42] = 9001
    m.emit(insn_abc(OP_GET, 14, 13, 4)); // leaf[42] -> 2-hop delegate lookup!
    m.emit(insn_abc(OP_ADD, 20, 20, 14));

    // 3) WeakRefs + Mark-Sweep GC
    // r15 = live_tbl, r16 = dead_tbl, r17 = weak_live, r18 = weak_dead
    m.emit(insn_abc(OP_NEWTABLE, 15, 0, 0));
    m.emit(insn_abc(OP_NEWTABLE, 16, 0, 0));
    m.emit(insn_abc(OP_NEWSLOT, 15, 4, 5));
    m.emit(insn_abc(OP_NEWSLOT, 16, 4, 5));
    m.emit(insn_abc(OP_WEAKREF, 17, 15, 0));
    m.emit(insn_abc(OP_WEAKREF, 18, 16, 0));
    m.emit(insn_abc(OP_LOADNULLS, 16, 1, 0)); // Drop strong ref to dead_tbl!
    m.emit(insn_abc(OP_GC, 19, 0, 0)); // Run GC -> dead_tbl reclaimed, weak_dead nullified!
    m.emit(insn_abc(OP_ADD, 20, 20, 19));
    m.emit(insn_abc(OP_DEREFWEAK, 14, 17, 0)); // should still be live Table
    m.emit(insn_abc(OP_GET, 14, 14, 4)); // 9001
    m.emit(insn_abc(OP_ADD, 20, 20, 14));
    m.emit(insn_abc(OP_DEREFWEAK, 14, 18, 0)); // should be Null!
    m.emit(insn_abc(OP_EQ, 14, 14, 2)); // 14 == null -> true (1)
    let jz_weak = m.emit(insn_as16(OP_JZ, 14, 0));
    m.emit(insn_as16(OP_LOADINT, 4, 777));
    m.emit(insn_abc(OP_ADD, 20, 20, 4));
    let after_weak = m.pos();
    m.patch_s16(jz_weak, after_weak);

    // 4) Cooperative Generators: interleave fib_gen(40) and patrol_gen(40)
    m.emit(insn_au16(OP_CLOSURE, 11, 3)); // gen_fib_stream
    m.emit(insn_as16(OP_LOADINT, 12, 40));
    m.emit(insn_abc(OP_NEWGEN, 15, 11, 1)); // r15 = fib_gen

    m.emit(insn_au16(OP_CLOSURE, 11, 4)); // gen_patrol_ai
    m.emit(insn_as16(OP_LOADINT, 12, 40));
    m.emit(insn_abc(OP_NEWGEN, 16, 11, 1)); // r16 = patrol_gen

    m.emit(insn_as16(OP_LOADINT, 21, 0)); // step i = 0
    m.emit(insn_as16(OP_LOADINT, 22, 40));
    m.emit(insn_as16(OP_LOADINT, 23, 1));
    m.emit(insn_as16(OP_LOADINT, 24, 5));
    let gen_lp = m.pos();
    m.emit(insn_abc(OP_LT, 25, 21, 22));
    let jz_gen = m.emit(insn_as16(OP_JZ, 25, 0));
    m.emit(insn_abc(OP_RESUME, 26, 15, 24)); // v_fib = resume(fib_gen, seed)
    m.emit(insn_abc(OP_RESUME, 27, 16, 26)); // v_ai  = resume(patrol_gen, v_fib)
    m.emit(insn_abc(OP_ADD, 20, 20, 26));
    m.emit(insn_abc(OP_BXOR, 20, 20, 27));
    m.emit(insn_abc(OP_MOVE, 24, 27, 0));
    m.emit(insn_abc(OP_ADD, 21, 21, 23));
    let jb_gen = m.emit(insn_as16(OP_JMP, 0, 0));
    m.patch_s16(jb_gen, gen_lp);
    let after_gen = m.pos();
    m.patch_s16(jz_gen, after_gen);

    // 5) Tail-call accumulator of depth 1500
    m.emit(insn_au16(OP_CLOSURE, 11, 6)); // make_tail_acc
    m.emit(insn_au16(OP_LOADK, 12, k_seed));
    m.emit(insn_abc(OP_CALL, 13, 11, 1)); // r13 = tail_acc closure
    m.emit(insn_au16(OP_LOADK, 4, k_tail));
    m.emit(insn_abc(OP_NEWSLOT, 1, 4, 13)); // root["tail_acc"] = r13
    m.emit(insn_as16(OP_LOADINT, 14, 1500)); // n = 1500
    m.emit(insn_as16(OP_LOADINT, 15, 19));   // acc = 19
    m.emit(insn_abc(OP_CALL, 16, 13, 2));    // r16 = tail_acc(1500, 19)
    m.emit(insn_abc(OP_ADD, 20, 20, 16));

    // Return r20
    m.emit(insn_abc(OP_RETURN, 20, 0, 0));

    protos[0] = m.finish("main", 0, 32, SmallVec::new());
    protos
}
