(module
  ;; ===========================================================================
  ;; dense-brtable-dfa-vm (Wasm 1.0 MVP - Heavy Workload)
  ;;
  ;; Handcrafted Wasm 1.0 256-way `br_table` bytecode VM + 64-way `br_table`
  ;; protocol DFA engine stressing:
  ;;   - Full 256-target dense `br_table` jump-table lowering + `$default`
  ;;     fallback target (for out-of-range extended opcodes 256..319)
  ;;   - 259-level nested structured block stacks & break depths (br 0..257)
  ;;   - Nested inner 16-way / 8-way / 4-way `br_table` sub-dispatchers
  ;;   - Complete hybrid register + operand-stack + 64-bit wide + f64 + DFA
  ;;     ISA executing 4 synthesized bytecode programs (~196,000 instructions)
  ;;   - Secondary 64-way nested `br_table` protocol lexer scanning 32 KiB
  ;; ===========================================================================

  ;; 4 pages (256 KiB):
  ;;   0x00000..0x0FFFF: Bytecode program memory (16,384 x 32-bit instructions)
  ;;   0x10000..0x1003F: 16 x i32 registers (r0..r15)
  ;;   0x10040..0x1007F:  8 x i64 wide registers (w0..w7)
  ;;   0x10080..0x100BF:  8 x f64 coprocessor registers (f0..f7)
  ;;   0x10100..0x10503: 257-entry opcode execution histogram (0..255 + default)
  ;;   0x11000..0x14FFF: Operand stack (4,096 x i32)
  ;;   0x15000..0x15FFF: Call frame stack (1,024 x i32)
  ;;   0x16000..0x17FFF: DFA counters & telemetry
  ;;   0x18000..0x27FFF: VM scratch RAM (64 KiB)
  ;;   0x28000..0x37FFF: Protocol DFA input stream (64 KiB)
  (memory 4)

  ;; Deterministic xorshift32 helper for program & buffer synthesis
  (func $next_rng (param $s i32) (result i32)
    nop
    (local.set $s (i32.xor (local.get $s) (i32.shl (local.get $s) (i32.const 13))))
    (local.set $s (i32.xor (local.get $s) (i32.shr_u (local.get $s) (i32.const 17))))
    (i32.xor (local.get $s) (i32.shl (local.get $s) (i32.const 5)))
  )

  ;; Pack a 32-bit VM instruction: op(10) | rd(4) | rs1(4) | rs2(4) | imm(10)
  (func $pack_inst (param $op i32) (param $rd i32) (param $rs1 i32) (param $rs2 i32) (param $imm i32) (result i32)
    (i32.or
      (i32.or
        (i32.and (local.get $op) (i32.const 0x3ff))
        (i32.shl (i32.and (local.get $rd) (i32.const 15)) (i32.const 10)))
      (i32.or
        (i32.or
          (i32.shl (i32.and (local.get $rs1) (i32.const 15)) (i32.const 14))
          (i32.shl (i32.and (local.get $rs2) (i32.const 15)) (i32.const 18)))
        (i32.shl (i32.and (local.get $imm) (i32.const 0x3ff)) (i32.const 22))))
  )

  ;; Reset all VM architectural state, scratch RAM, histogram, and protocol stream
  (func $init_vm_state (param $seed i32)
    (local $i i32)
    (local $s i32)
    (local.set $s (local.get $seed))

    ;; Initialize 16 integer registers
    (local.set $i (i32.const 0))
    (loop $init_r
      (local.set $s (call $next_rng (local.get $s)))
      (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $i) (i32.const 2))) (local.get $s))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $init_r (i32.lt_u (local.get $i) (i32.const 16)))
    )

    ;; Initialize 8 wide 64-bit registers & 8 finite f64 registers
    (local.set $i (i32.const 0))
    (loop $init_wf
      (local.set $s (call $next_rng (local.get $s)))
      (i64.store
        (i32.add (i32.const 0x10040) (i32.shl (local.get $i) (i32.const 3)))
        (i64.or (i64.extend_i32_u (local.get $s)) (i64.shl (i64.extend_i32_u (i32.xor (local.get $s) (i32.const 0x9e3779b9))) (i64.const 32))))
      (f64.store
        (i32.add (i32.const 0x10080) (i32.shl (local.get $i) (i32.const 3)))
        (f64.mul (f64.convert_i32_s (i32.sub (i32.and (local.get $s) (i32.const 255)) (i32.const 128))) (f64.const 0.125)))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $init_wf (i32.lt_u (local.get $i) (i32.const 8)))
    )

    ;; Zero opcode histogram (257 words) and DFA telemetry
    (local.set $i (i32.const 0))
    (loop $zero_hist
      (i32.store (i32.add (i32.const 0x10100) (i32.shl (local.get $i) (i32.const 2))) (i32.const 0))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $zero_hist (i32.lt_u (local.get $i) (i32.const 258)))
    )
    (i32.store (i32.const 0x16000) (i32.const 0))
    (i32.store (i32.const 0x16004) (i32.const 0))

    ;; Seed full operand stack (4,096 words) so every wraparound read is 100% deterministic
    (local.set $i (i32.const 0))
    (loop $init_stk
      (local.set $s (call $next_rng (local.get $s)))
      (i32.store (i32.add (i32.const 0x11000) (i32.shl (local.get $i) (i32.const 2))) (local.get $s))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $init_stk (i32.lt_u (local.get $i) (i32.const 4096)))
    )

    ;; Initialize 64 KiB VM scratch RAM (16,384 words)
    (local.set $i (i32.const 0))
    (loop $init_ram
      (local.set $s (call $next_rng (local.get $s)))
      (i32.store (i32.add (i32.const 0x18000) (i32.shl (local.get $i) (i32.const 2))) (local.get $s))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $init_ram (i32.lt_u (local.get $i) (i32.const 16384)))
    )
  )

  ;; Synthesize a deterministic bytecode program into 0x00000..0x0FFFF.
  ;; mode=0: full 256-opcode + default-escape stress mix
  ;; mode=1: ARX crypto + memory scatter/gather + wide 64-bit mix
  ;; mode=2: stack-machine + control-flow + inner br_table mix
  ;; mode=3: hybrid f64 DSP + protocol DFA macro-op mix
  (func $synth_program (param $mode i32) (param $len i32) (param $seed i32)
    (local $i i32)
    (local $s i32)
    (local $op i32)
    (local $rd i32)
    (local $rs1 i32)
    (local $rs2 i32)
    (local $imm i32)

    (local.set $s (local.get $seed))
    (local.set $i (i32.const 0))
    (loop $gen
      (local.set $s (call $next_rng (local.get $s)))
      (local.set $rd  (i32.and (i32.shr_u (local.get $s) (i32.const 8)) (i32.const 15)))
      (local.set $rs1 (i32.and (i32.shr_u (local.get $s) (i32.const 12)) (i32.const 15)))
      (local.set $rs2 (i32.and (i32.shr_u (local.get $s) (i32.const 16)) (i32.const 15)))
      (local.set $imm (i32.and (i32.shr_u (local.get $s) (i32.const 20)) (i32.const 0x3ff)))

      ;; Select opcode distribution by mode (avoid 0xFF=HALT and avoid unbounded backward loops)
      (if (i32.eqz (local.get $mode))
        (then
          ;; Full 0..254 + default escapes 256..287 (~11% default fallback hits!)
          (local.set $op (i32.rem_u (local.get $s) (i32.const 287)))
          (if (i32.eq (local.get $op) (i32.const 0xff))
            (then (local.set $op (i32.const 0x100))))
          ;; Avoid 0x8E backward loop in random stream
          (if (i32.eq (local.get $op) (i32.const 0x8e))
            (then (local.set $op (i32.const 0x8f))))
        )
        (else
          (if (i32.eq (local.get $mode) (i32.const 1))
            (then
              ;; Crypto + Memory + Wide64 + escapes
              (local.set $op (i32.and (local.get $s) (i32.const 127)))
              (if (i32.lt_u (local.get $op) (i32.const 32))
                (then (local.set $op (i32.add (local.get $op) (i32.const 0x20))))
                (else
                  (if (i32.lt_u (local.get $op) (i32.const 64))
                    (then (local.set $op (i32.add (i32.sub (local.get $op) (i32.const 32)) (i32.const 0x60))))
                    (else
                      (if (i32.lt_u (local.get $op) (i32.const 112))
                        (then (local.set $op (i32.add (i32.and (local.get $op) (i32.const 31)) (i32.const 0xa0))))
                        (else (local.set $op (i32.add (i32.const 0x100) (i32.and (local.get $op) (i32.const 15)))))
                      )
                    )
                  )
                )
              )
            )
            (else
              (if (i32.eq (local.get $mode) (i32.const 2))
                (then
                  ;; Stack + Control Flow + inner br_tables + ALU
                  (local.set $op (i32.and (local.get $s) (i32.const 127)))
                  (if (i32.lt_u (local.get $op) (i32.const 32))
                    (then (local.set $op (i32.add (local.get $op) (i32.const 0x40))))
                    (else
                      (if (i32.lt_u (local.get $op) (i32.const 64))
                        (then
                          (local.set $op (i32.add (i32.sub (local.get $op) (i32.const 32)) (i32.const 0x80)))
                          (if (i32.eq (local.get $op) (i32.const 0x8e))
                            (then (local.set $op (i32.const 0x90))))
                        )
                        (else
                          (local.set $op (i32.and (local.get $op) (i32.const 31)))
                        )
                      )
                    )
                  )
                )
                (else
                  ;; Hybrid f64 DSP + Protocol DFA macro-ops + escapes
                  (local.set $op (i32.and (local.get $s) (i32.const 63)))
                  (if (i32.lt_u (local.get $op) (i32.const 32))
                    (then (local.set $op (i32.add (local.get $op) (i32.const 0xc0))))
                    (else
                      (local.set $op (i32.add (i32.sub (local.get $op) (i32.const 32)) (i32.const 0xe0)))
                      (if (i32.eq (local.get $op) (i32.const 0xff))
                        (then (local.set $op (i32.const 0x105))))
                    )
                  )
                )
              )
            )
          )
        )
      )

      ;; Guarantee explicit coverage of every opcode 0..254 + 256..271 in the prefix of mode 0
      (if (i32.and (i32.eqz (local.get $mode)) (i32.lt_u (local.get $i) (i32.const 272)))
        (then
          (local.set $op (local.get $i))
          (if (i32.eq (local.get $op) (i32.const 0xff))
            (then (local.set $op (i32.const 0x100))))
          (if (i32.eq (local.get $op) (i32.const 0x8e))
            (then (local.set $op (i32.const 0x8f))))
        )
      )

      (i32.store
        (i32.shl (local.get $i) (i32.const 2))
        (call $pack_inst (local.get $op) (local.get $rd) (local.get $rs1) (local.get $rs2) (local.get $imm)))

      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $gen (i32.lt_u (local.get $i) (i32.sub (local.get $len) (i32.const 1))))
    )

    ;; Terminate program with explicit HALT (0xFF)
    (i32.store
      (i32.shl (i32.sub (local.get $len) (i32.const 1)) (i32.const 2))
      (call $pack_inst (i32.const 0xff) (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 0)))
  )

  ;; Engine 1: Full 256-case nested br_table bytecode dispatcher
  (func $exec_bytecode_vm (param $prog_len i32) (param $max_steps i32) (result i64)
    (local $pc i32)
    (local $steps i32)
    (local $inst i32)
    (local $op i32)
    (local $rd i32)
    (local $rs1 i32)
    (local $rs2 i32)
    (local $imm i32)
    (local $v1 i32)
    (local $v2 i32)
    (local $sp i32)
    (local $csp i32)
    (local $dfa_state i32)
    (local $dfa_acc i32)
    (local $acc64 i64)
    (local $tmp i32)
    (local $tmp2 i32)
    (local $w1 i64)
    (local $w2 i64)
    (local $f1 f64)

    (local.set $pc (i32.const 0))
    (local.set $steps (i32.const 0))
    (local.set $sp (i32.const 32))
    (local.set $csp (i32.const 0))
    (local.set $dfa_state (i32.const 1))
    (local.set $dfa_acc (i32.const 0x811c9dc5))
    (local.set $acc64 (i64.const 0xcbf29ce484222325))

    (block $halt
      (loop $dispatch
        (br_if $halt (i32.ge_u (local.get $steps) (local.get $max_steps)))
        (br_if $halt (i32.ge_u (local.get $pc) (local.get $prog_len)))

        (local.set $inst (i32.load (i32.shl (local.get $pc) (i32.const 2))))
        (local.set $pc (i32.add (local.get $pc) (i32.const 1)))
        (local.set $steps (i32.add (local.get $steps) (i32.const 1)))

        (local.set $op  (i32.and (local.get $inst) (i32.const 0x3ff)))
        (local.set $rd  (i32.and (i32.shr_u (local.get $inst) (i32.const 10)) (i32.const 15)))
        (local.set $rs1 (i32.and (i32.shr_u (local.get $inst) (i32.const 14)) (i32.const 15)))
        (local.set $rs2 (i32.and (i32.shr_u (local.get $inst) (i32.const 18)) (i32.const 15)))
        (local.set $imm (i32.shr_u (local.get $inst) (i32.const 22)))

        (local.set $v1 (i32.load (i32.add (i32.const 0x10000) (i32.shl (local.get $rs1) (i32.const 2)))))
        (local.set $v2 (i32.load (i32.add (i32.const 0x10000) (i32.shl (local.get $rs2) (i32.const 2)))))

        ;; Record opcode histogram (slot 256 tracks default-fallback hits)
        (local.set $tmp (select (local.get $op) (i32.const 256) (i32.lt_u (local.get $op) (i32.const 256))))
        (local.set $tmp (i32.add (i32.const 0x10100) (i32.shl (local.get $tmp) (i32.const 2))))
        (i32.store (local.get $tmp) (i32.add (i32.load (local.get $tmp)) (i32.const 1)))

        ;; 256-target nested block stack + default fallback br_table
        (block $done_op
          (block $b255
          (block $b254
          (block $b253
          (block $b252
          (block $b251
          (block $b250
          (block $b249
          (block $b248
          (block $b247
          (block $b246
          (block $b245
          (block $b244
          (block $b243
          (block $b242
          (block $b241
          (block $b240
          (block $b239
          (block $b238
          (block $b237
          (block $b236
          (block $b235
          (block $b234
          (block $b233
          (block $b232
          (block $b231
          (block $b230
          (block $b229
          (block $b228
          (block $b227
          (block $b226
          (block $b225
          (block $b224
          (block $b223
          (block $b222
          (block $b221
          (block $b220
          (block $b219
          (block $b218
          (block $b217
          (block $b216
          (block $b215
          (block $b214
          (block $b213
          (block $b212
          (block $b211
          (block $b210
          (block $b209
          (block $b208
          (block $b207
          (block $b206
          (block $b205
          (block $b204
          (block $b203
          (block $b202
          (block $b201
          (block $b200
          (block $b199
          (block $b198
          (block $b197
          (block $b196
          (block $b195
          (block $b194
          (block $b193
          (block $b192
          (block $b191
          (block $b190
          (block $b189
          (block $b188
          (block $b187
          (block $b186
          (block $b185
          (block $b184
          (block $b183
          (block $b182
          (block $b181
          (block $b180
          (block $b179
          (block $b178
          (block $b177
          (block $b176
          (block $b175
          (block $b174
          (block $b173
          (block $b172
          (block $b171
          (block $b170
          (block $b169
          (block $b168
          (block $b167
          (block $b166
          (block $b165
          (block $b164
          (block $b163
          (block $b162
          (block $b161
          (block $b160
          (block $b159
          (block $b158
          (block $b157
          (block $b156
          (block $b155
          (block $b154
          (block $b153
          (block $b152
          (block $b151
          (block $b150
          (block $b149
          (block $b148
          (block $b147
          (block $b146
          (block $b145
          (block $b144
          (block $b143
          (block $b142
          (block $b141
          (block $b140
          (block $b139
          (block $b138
          (block $b137
          (block $b136
          (block $b135
          (block $b134
          (block $b133
          (block $b132
          (block $b131
          (block $b130
          (block $b129
          (block $b128
          (block $b127
          (block $b126
          (block $b125
          (block $b124
          (block $b123
          (block $b122
          (block $b121
          (block $b120
          (block $b119
          (block $b118
          (block $b117
          (block $b116
          (block $b115
          (block $b114
          (block $b113
          (block $b112
          (block $b111
          (block $b110
          (block $b109
          (block $b108
          (block $b107
          (block $b106
          (block $b105
          (block $b104
          (block $b103
          (block $b102
          (block $b101
          (block $b100
          (block $b99
          (block $b98
          (block $b97
          (block $b96
          (block $b95
          (block $b94
          (block $b93
          (block $b92
          (block $b91
          (block $b90
          (block $b89
          (block $b88
          (block $b87
          (block $b86
          (block $b85
          (block $b84
          (block $b83
          (block $b82
          (block $b81
          (block $b80
          (block $b79
          (block $b78
          (block $b77
          (block $b76
          (block $b75
          (block $b74
          (block $b73
          (block $b72
          (block $b71
          (block $b70
          (block $b69
          (block $b68
          (block $b67
          (block $b66
          (block $b65
          (block $b64
          (block $b63
          (block $b62
          (block $b61
          (block $b60
          (block $b59
          (block $b58
          (block $b57
          (block $b56
          (block $b55
          (block $b54
          (block $b53
          (block $b52
          (block $b51
          (block $b50
          (block $b49
          (block $b48
          (block $b47
          (block $b46
          (block $b45
          (block $b44
          (block $b43
          (block $b42
          (block $b41
          (block $b40
          (block $b39
          (block $b38
          (block $b37
          (block $b36
          (block $b35
          (block $b34
          (block $b33
          (block $b32
          (block $b31
          (block $b30
          (block $b29
          (block $b28
          (block $b27
          (block $b26
          (block $b25
          (block $b24
          (block $b23
          (block $b22
          (block $b21
          (block $b20
          (block $b19
          (block $b18
          (block $b17
          (block $b16
          (block $b15
          (block $b14
          (block $b13
          (block $b12
          (block $b11
          (block $b10
          (block $b9
          (block $b8
          (block $b7
          (block $b6
          (block $b5
          (block $b4
          (block $b3
          (block $b2
          (block $b1
          (block $b0
          (block $default
            (br_table $b0 $b1 $b2 $b3 $b4 $b5 $b6 $b7 $b8 $b9 $b10 $b11 $b12 $b13 $b14 $b15 $b16 $b17 $b18 $b19 $b20 $b21 $b22 $b23 $b24 $b25 $b26 $b27 $b28 $b29 $b30 $b31 $b32 $b33 $b34 $b35 $b36 $b37 $b38 $b39 $b40 $b41 $b42 $b43 $b44 $b45 $b46 $b47 $b48 $b49 $b50 $b51 $b52 $b53 $b54 $b55 $b56 $b57 $b58 $b59 $b60 $b61 $b62 $b63 $b64 $b65 $b66 $b67 $b68 $b69 $b70 $b71 $b72 $b73 $b74 $b75 $b76 $b77 $b78 $b79 $b80 $b81 $b82 $b83 $b84 $b85 $b86 $b87 $b88 $b89 $b90 $b91 $b92 $b93 $b94 $b95 $b96 $b97 $b98 $b99 $b100 $b101 $b102 $b103 $b104 $b105 $b106 $b107 $b108 $b109 $b110 $b111 $b112 $b113 $b114 $b115 $b116 $b117 $b118 $b119 $b120 $b121 $b122 $b123 $b124 $b125 $b126 $b127 $b128 $b129 $b130 $b131 $b132 $b133 $b134 $b135 $b136 $b137 $b138 $b139 $b140 $b141 $b142 $b143 $b144 $b145 $b146 $b147 $b148 $b149 $b150 $b151 $b152 $b153 $b154 $b155 $b156 $b157 $b158 $b159 $b160 $b161 $b162 $b163 $b164 $b165 $b166 $b167 $b168 $b169 $b170 $b171 $b172 $b173 $b174 $b175 $b176 $b177 $b178 $b179 $b180 $b181 $b182 $b183 $b184 $b185 $b186 $b187 $b188 $b189 $b190 $b191 $b192 $b193 $b194 $b195 $b196 $b197 $b198 $b199 $b200 $b201 $b202 $b203 $b204 $b205 $b206 $b207 $b208 $b209 $b210 $b211 $b212 $b213 $b214 $b215 $b216 $b217 $b218 $b219 $b220 $b221 $b222 $b223 $b224 $b225 $b226 $b227 $b228 $b229 $b230 $b231 $b232 $b233 $b234 $b235 $b236 $b237 $b238 $b239 $b240 $b241 $b242 $b243 $b244 $b245 $b246 $b247 $b248 $b249 $b250 $b251 $b252 $b253 $b254 $b255 $default (local.get $op))
          )
          ;; === $default fallback (op >= 256): 16-way extended escape dispatcher ===
          (block $esc_done
            (block $e15 (block $e14 (block $e13 (block $e12
            (block $e11 (block $e10 (block $e9  (block $e8
            (block $e7  (block $e6  (block $e5  (block $e4
            (block $e3  (block $e2  (block $e1  (block $e0
              (br_table $e0 $e1 $e2 $e3 $e4 $e5 $e6 $e7 $e8 $e9 $e10 $e11 $e12 $e13 $e14 $e15
                (i32.and (i32.sub (local.get $op) (i32.const 256)) (i32.const 15)))
            )
              (local.set $acc64 (i64.add (local.get $acc64) (i64.extend_i32_u (i32.xor (local.get $v1) (local.get $imm))))) (br $esc_done))
              (local.set $acc64 (i64.xor (local.get $acc64) (i64.shl (i64.extend_i32_u (local.get $v2)) (i64.const 17)))) (br $esc_done))
              (local.set $acc64 (i64.mul (local.get $acc64) (i64.const 0x100000001b3))) (br $esc_done))
              (local.set $acc64 (i64.rotl (local.get $acc64) (i64.const 11))) (br $esc_done))
              (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.rotl (i32.xor (local.get $v1) (local.get $v2)) (i32.const 9))) (br $esc_done))
              (local.set $dfa_acc (i32.xor (local.get $dfa_acc) (i32.mul (local.get $v1) (i32.const 2654435761)))) (br $esc_done))
              (local.set $dfa_state (i32.and (i32.add (local.get $dfa_state) (local.get $imm)) (i32.const 63))) (br $esc_done))
              (local.set $acc64 (i64.sub (local.get $acc64) (i64.extend_i32_u (local.get $op)))) (br $esc_done))
              (local.set $acc64 (i64.rotr (i64.xor (local.get $acc64) (i64.extend_i32_u (local.get $v1))) (i64.const 19))) (br $esc_done))
              (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.add (local.get $v1) (i32.mul (local.get $v2) (i32.const 3)))) (br $esc_done))
              (local.set $dfa_acc (i32.rotl (i32.add (local.get $dfa_acc) (local.get $v2)) (i32.const 7))) (br $esc_done))
              (local.set $acc64 (i64.xor (local.get $acc64) (i64.load (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3)))))) (br $esc_done))
              (local.set $acc64 (i64.add (local.get $acc64) (i64.extend_i32_u (local.get $steps)))) (br $esc_done))
              (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.xor (local.get $v1) (local.get $dfa_acc))) (br $esc_done))
              (local.set $acc64 (i64.mul (i64.xor (local.get $acc64) (i64.extend_i32_u (local.get $dfa_state))) (i64.const 0x100000001b3))) (br $esc_done))
              (local.set $acc64 (i64.xor (local.get $acc64) (i64.const 0x9e3779b97f4a7c15)))
          )
          (br $done_op)
          ) ;; op 0x00: ADD_IMM
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.add (local.get $v1) (local.get $imm)))
            (br $done_op)
          ) ;; op 0x01: SUB_IMM
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.sub (local.get $v1) (local.get $imm)))
            (br $done_op)
          ) ;; op 0x02: MUL_IMM
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.mul (local.get $v1) (i32.or (local.get $imm) (i32.const 1))))
            (br $done_op)
          ) ;; op 0x03: XOR_IMM
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.xor (local.get $v1) (local.get $imm)))
            (br $done_op)
          ) ;; op 0x04: OR_IMM
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.or (local.get $v1) (local.get $imm)))
            (br $done_op)
          ) ;; op 0x05: AND_IMM
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.and (local.get $v1) (i32.or (local.get $imm) (i32.const 0xff0000))))
            (br $done_op)
          ) ;; op 0x06: SHL_IMM
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.shl (local.get $v1) (i32.and (local.get $imm) (i32.const 31))))
            (br $done_op)
          ) ;; op 0x07: SHR_U_IMM
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.shr_u (local.get $v1) (i32.and (local.get $imm) (i32.const 31))))
            (br $done_op)
          ) ;; op 0x08: SHR_S_IMM
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.shr_s (local.get $v1) (i32.and (local.get $imm) (i32.const 31))))
            (br $done_op)
          ) ;; op 0x09: ROTL_IMM
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.rotl (local.get $v1) (i32.and (local.get $imm) (i32.const 31))))
            (br $done_op)
          ) ;; op 0x0a: ROTR_IMM
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.rotr (local.get $v1) (i32.and (local.get $imm) (i32.const 31))))
            (br $done_op)
          ) ;; op 0x0b: CLZ
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.add (i32.clz (local.get $v1)) (local.get $v2)))
            (br $done_op)
          ) ;; op 0x0c: CTZ
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.add (i32.ctz (local.get $v1)) (local.get $v2)))
            (br $done_op)
          ) ;; op 0x0d: POPCNT
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.xor (i32.popcnt (local.get $v1)) (local.get $v2)))
            (br $done_op)
          ) ;; op 0x0e: BSWAP32
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.or
              (i32.or (i32.shl (i32.and (local.get $v1) (i32.const 0xff)) (i32.const 24))
                      (i32.shl (i32.and (local.get $v1) (i32.const 0xff00)) (i32.const 8)))
              (i32.or (i32.shr_u (i32.and (local.get $v1) (i32.const 0xff0000)) (i32.const 8))
                      (i32.shr_u (local.get $v1) (i32.const 24)))))
            (br $done_op)
          ) ;; op 0x0f: NIBBLE_SWAP
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.or (i32.shl (i32.and (local.get $v1) (i32.const 0x0f0f0f0f)) (i32.const 4)) (i32.shr_u (i32.and (local.get $v1) (i32.const 0xf0f0f0f0)) (i32.const 4))))
            (br $done_op)
          ) ;; op 0x10: NEG
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.sub (i32.const 0) (local.get $v1)))
            (br $done_op)
          ) ;; op 0x11: ABS
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (select (i32.sub (i32.const 0) (local.get $v1)) (local.get $v1) (i32.lt_s (local.get $v1) (i32.const 0))))
            (br $done_op)
          ) ;; op 0x12: NOT
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.xor (local.get $v1) (i32.const -1)))
            (br $done_op)
          ) ;; op 0x13: INC_MIX
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.add (local.get $v1) (i32.const 0x9e3779b9)))
            (br $done_op)
          ) ;; op 0x14: DEC_MIX
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.sub (local.get $v1) (i32.const 0x7f4a7c15)))
            (br $done_op)
          ) ;; op 0x15: LOAD_HI_IMM
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.xor (local.get $v1) (i32.shl (local.get $imm) (i32.const 16))))
            (br $done_op)
          ) ;; op 0x16: MOV_MIX
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.add (local.get $v1) (i32.const 1)))
            (br $done_op)
          ) ;; op 0x17: CMOV_NZ
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (select (local.get $v1) (local.get $v2) (i32.ne (i32.and (local.get $imm) (i32.const 1)) (i32.const 0))))
            (br $done_op)
          ) ;; op 0x18: CMOV_Z
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (select (local.get $v2) (local.get $v1) (i32.eqz (i32.and (local.get $v1) (i32.const 1)))))
            (br $done_op)
          ) ;; op 0x19: SAT_ADD_IMM
            (local.set $tmp (i32.add (local.get $v1) (local.get $imm)))
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (select (i32.const 0x7fffffff) (local.get $tmp) (i32.lt_u (local.get $tmp) (local.get $v1))))
            (br $done_op)
          ) ;; op 0x1a: SAT_SUB_IMM
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (select (i32.sub (local.get $v1) (local.get $imm)) (i32.const 0) (i32.ge_u (local.get $v1) (local.get $imm))))
            (br $done_op)
          ) ;; op 0x1b: GRAY_ENC
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.xor (local.get $v1) (i32.shr_u (local.get $v1) (i32.const 1))))
            (br $done_op)
          ) ;; op 0x1c: GRAY_DEC
            (local.set $tmp (i32.xor (local.get $v1) (i32.shr_u (local.get $v1) (i32.const 16))))
            (local.set $tmp (i32.xor (local.get $tmp) (i32.shr_u (local.get $tmp) (i32.const 8))))
            (local.set $tmp (i32.xor (local.get $tmp) (i32.shr_u (local.get $tmp) (i32.const 4))))
            (local.set $tmp (i32.xor (local.get $tmp) (i32.shr_u (local.get $tmp) (i32.const 2))))
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.xor (local.get $tmp) (i32.shr_u (local.get $tmp) (i32.const 1))))
            (br $done_op)
          ) ;; op 0x1d: PARITY_MIX
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.xor (local.get $v2) (i32.and (i32.popcnt (local.get $v1)) (i32.const 1))))
            (br $done_op)
          ) ;; op 0x1e: SIGNEXT16
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.shr_s (i32.shl (local.get $v1) (i32.const 16)) (i32.const 16)))
            (br $done_op)
          ) ;; op 0x1f: SIGNEXT8
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.shr_s (i32.shl (local.get $v1) (i32.const 24)) (i32.const 24)))
            (br $done_op)
          ) ;; op 0x20: ADD
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.add (local.get $v1) (local.get $v2)))
            (br $done_op)
          ) ;; op 0x21: SUB
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.sub (local.get $v1) (local.get $v2)))
            (br $done_op)
          ) ;; op 0x22: MUL
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.mul (local.get $v1) (local.get $v2)))
            (br $done_op)
          ) ;; op 0x23: XOR
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.xor (local.get $v1) (local.get $v2)))
            (br $done_op)
          ) ;; op 0x24: OR
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.or (local.get $v1) (local.get $v2)))
            (br $done_op)
          ) ;; op 0x25: AND
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.and (local.get $v1) (local.get $v2)))
            (br $done_op)
          ) ;; op 0x26: ANDN
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.and (local.get $v1) (i32.xor (local.get $v2) (i32.const -1))))
            (br $done_op)
          ) ;; op 0x27: NAND
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.xor (i32.and (local.get $v1) (local.get $v2)) (i32.const -1)))
            (br $done_op)
          ) ;; op 0x28: NOR
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.xor (i32.or (local.get $v1) (local.get $v2)) (i32.const -1)))
            (br $done_op)
          ) ;; op 0x29: XNOR
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.xor (i32.xor (local.get $v1) (local.get $v2)) (i32.const -1)))
            (br $done_op)
          ) ;; op 0x2a: SHL
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.shl (local.get $v1) (i32.and (local.get $v2) (i32.const 31))))
            (br $done_op)
          ) ;; op 0x2b: SHR_U
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.shr_u (local.get $v1) (i32.and (local.get $v2) (i32.const 31))))
            (br $done_op)
          ) ;; op 0x2c: SHR_S
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.shr_s (local.get $v1) (i32.and (local.get $v2) (i32.const 31))))
            (br $done_op)
          ) ;; op 0x2d: ROTL
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.rotl (local.get $v1) (i32.and (local.get $v2) (i32.const 31))))
            (br $done_op)
          ) ;; op 0x2e: ROTR
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.rotr (local.get $v1) (i32.and (local.get $v2) (i32.const 31))))
            (br $done_op)
          ) ;; op 0x2f: DIV_U_SAFE
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.div_u (local.get $v1) (i32.or (local.get $v2) (i32.const 1))))
            (br $done_op)
          ) ;; op 0x30: REM_U_SAFE
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.rem_u (local.get $v1) (i32.or (local.get $v2) (i32.const 1))))
            (br $done_op)
          ) ;; op 0x31: DIV_S_SAFE
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.div_s (i32.and (local.get $v1) (i32.const 0x7fffffff)) (i32.or (i32.and (local.get $v2) (i32.const 0x7fff)) (i32.const 1))))
            (br $done_op)
          ) ;; op 0x32: REM_S_SAFE
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.rem_s (i32.and (local.get $v1) (i32.const 0x7fffffff)) (i32.or (i32.and (local.get $v2) (i32.const 0x7fff)) (i32.const 1))))
            (br $done_op)
          ) ;; op 0x33: MIN_S
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (select (local.get $v1) (local.get $v2) (i32.lt_s (local.get $v1) (local.get $v2))))
            (br $done_op)
          ) ;; op 0x34: MAX_S
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (select (local.get $v1) (local.get $v2) (i32.gt_s (local.get $v1) (local.get $v2))))
            (br $done_op)
          ) ;; op 0x35: MIN_U
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (select (local.get $v1) (local.get $v2) (i32.lt_u (local.get $v1) (local.get $v2))))
            (br $done_op)
          ) ;; op 0x36: MAX_U
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (select (local.get $v1) (local.get $v2) (i32.gt_u (local.get $v1) (local.get $v2))))
            (br $done_op)
          ) ;; op 0x37: AVG_U
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.add (i32.and (local.get $v1) (local.get $v2)) (i32.shr_u (i32.xor (local.get $v1) (local.get $v2)) (i32.const 1))))
            (br $done_op)
          ) ;; op 0x38: MADD
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.add (i32.load (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2)))) (i32.mul (local.get $v1) (local.get $v2))))
            (br $done_op)
          ) ;; op 0x39: MSUB
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.sub (i32.load (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2)))) (i32.mul (local.get $v1) (local.get $v2))))
            (br $done_op)
          ) ;; op 0x3a: FNV32_STEP
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.mul (i32.xor (local.get $v1) (local.get $v2)) (i32.const 16777619)))
            (br $done_op)
          ) ;; op 0x3b: CRC32_BIT
            (local.set $tmp (i32.xor (local.get $v1) (local.get $v2)))
            (local.set $tmp (i32.xor (i32.shr_u (local.get $tmp) (i32.const 1)) (select (i32.const 0xedb88320) (i32.const 0) (i32.and (local.get $tmp) (i32.const 1)))))
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (local.get $tmp))
            (br $done_op)
          ) ;; op 0x3c: XORSHIFT32
            (local.set $tmp (i32.xor (local.get $v1) (i32.shl (local.get $v1) (i32.const 13))))
            (local.set $tmp (i32.xor (local.get $tmp) (i32.shr_u (local.get $tmp) (i32.const 17))))
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.xor (local.get $tmp) (i32.shl (local.get $tmp) (i32.const 5))))
            (br $done_op)
          ) ;; op 0x3d: MURMUR3_FMIX
            (local.set $tmp (i32.mul (i32.xor (local.get $v1) (i32.shr_u (local.get $v1) (i32.const 16))) (i32.const 0x85ebca6b)))
            (local.set $tmp (i32.mul (i32.xor (local.get $tmp) (i32.shr_u (local.get $tmp) (i32.const 13))) (i32.const 0xc2b2ae35)))
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.xor (local.get $tmp) (i32.shr_u (local.get $tmp) (i32.const 16))))
            (br $done_op)
          ) ;; op 0x3e: CLMUL4
            (local.set $tmp (i32.const 0))
            (local.set $tmp (i32.xor (local.get $tmp) (select (local.get $v1) (i32.const 0) (i32.and (local.get $v2) (i32.const 1)))))
            (local.set $tmp (i32.xor (local.get $tmp) (select (i32.shl (local.get $v1) (i32.const 1)) (i32.const 0) (i32.and (local.get $v2) (i32.const 2)))))
            (local.set $tmp (i32.xor (local.get $tmp) (select (i32.shl (local.get $v1) (i32.const 2)) (i32.const 0) (i32.and (local.get $v2) (i32.const 4)))))
            (local.set $tmp (i32.xor (local.get $tmp) (select (i32.shl (local.get $v1) (i32.const 3)) (i32.const 0) (i32.and (local.get $v2) (i32.const 8)))))
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (local.get $tmp))
            (br $done_op)
          ) ;; op 0x3f: MORTON_MIX
            (local.set $tmp (i32.and (local.get $v1) (i32.const 0xffff)))
            (local.set $tmp (i32.and (i32.or (local.get $tmp) (i32.shl (local.get $tmp) (i32.const 8))) (i32.const 0x00ff00ff)))
            (local.set $tmp (i32.and (i32.or (local.get $tmp) (i32.shl (local.get $tmp) (i32.const 4))) (i32.const 0x0f0f0f0f)))
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.xor (local.get $tmp) (local.get $v2)))
            (br $done_op)
          ) ;; op 0x40: PUSH_REG
            (i32.store (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2))) (local.get $v1))
            (local.set $sp (i32.and (i32.add (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (br $done_op)
          ) ;; op 0x41: POP_REG
            (local.set $sp (i32.and (i32.sub (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (local.set $tmp (i32.load (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2)))))
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (local.get $tmp))
            (br $done_op)
          ) ;; op 0x42: PUSH_IMM
            (i32.store (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2))) (i32.xor (local.get $imm) (local.get $v1)))
            (local.set $sp (i32.and (i32.add (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (br $done_op)
          ) ;; op 0x43: DUP
            (i32.store (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2))) (i32.load (i32.add (i32.const 0x11000) (i32.shl (i32.and (i32.sub (local.get $sp) (i32.const 1)) (i32.const 4095)) (i32.const 2)))))
            (local.set $sp (i32.and (i32.add (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (br $done_op)
          ) ;; op 0x44: DUP2
            (i32.store (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2))) (i32.load (i32.add (i32.const 0x11000) (i32.shl (i32.and (i32.sub (local.get $sp) (i32.const 2)) (i32.const 4095)) (i32.const 2)))))
            (local.set $sp (i32.and (i32.add (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (i32.store (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2))) (i32.load (i32.add (i32.const 0x11000) (i32.shl (i32.and (i32.sub (local.get $sp) (i32.const 2)) (i32.const 4095)) (i32.const 2)))))
            (local.set $sp (i32.and (i32.add (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (br $done_op)
          ) ;; op 0x45: DROP
            (local.set $sp (i32.and (i32.sub (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (br $done_op)
          ) ;; op 0x46: SWAP
            (local.set $sp (i32.and (i32.sub (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (local.set $tmp (i32.load (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2)))))
            (local.set $sp (i32.and (i32.sub (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (local.set $tmp2 (i32.load (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2)))))
            (i32.store (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2))) (local.get $tmp))
            (local.set $sp (i32.and (i32.add (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (i32.store (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2))) (local.get $tmp2))
            (local.set $sp (i32.and (i32.add (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (br $done_op)
          ) ;; op 0x47: ROT3
            (local.set $tmp (i32.load (i32.add (i32.const 0x11000) (i32.shl (i32.and (i32.sub (local.get $sp) (i32.const 3)) (i32.const 4095)) (i32.const 2)))))
            (i32.store (i32.add (i32.const 0x11000) (i32.shl (i32.and (i32.sub (local.get $sp) (i32.const 3)) (i32.const 4095)) (i32.const 2))) (i32.load (i32.add (i32.const 0x11000) (i32.shl (i32.and (i32.sub (local.get $sp) (i32.const 2)) (i32.const 4095)) (i32.const 2)))))
            (i32.store (i32.add (i32.const 0x11000) (i32.shl (i32.and (i32.sub (local.get $sp) (i32.const 2)) (i32.const 4095)) (i32.const 2))) (i32.load (i32.add (i32.const 0x11000) (i32.shl (i32.and (i32.sub (local.get $sp) (i32.const 1)) (i32.const 4095)) (i32.const 2)))))
            (i32.store (i32.add (i32.const 0x11000) (i32.shl (i32.and (i32.sub (local.get $sp) (i32.const 1)) (i32.const 4095)) (i32.const 2))) (local.get $tmp))
            (br $done_op)
          ) ;; op 0x48: OVER
            (i32.store (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2))) (i32.load (i32.add (i32.const 0x11000) (i32.shl (i32.and (i32.sub (local.get $sp) (i32.const 2)) (i32.const 4095)) (i32.const 2)))))
            (local.set $sp (i32.and (i32.add (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (br $done_op)
          ) ;; op 0x49: TUCK
            (local.set $sp (i32.and (i32.sub (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (local.set $tmp (i32.load (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2)))))
            (local.set $sp (i32.and (i32.sub (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (local.set $tmp2 (i32.load (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2)))))
            (i32.store (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2))) (local.get $tmp))
            (local.set $sp (i32.and (i32.add (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (i32.store (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2))) (local.get $tmp2))
            (local.set $sp (i32.and (i32.add (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (i32.store (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2))) (local.get $tmp))
            (local.set $sp (i32.and (i32.add (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (br $done_op)
          ) ;; op 0x4a: NIP
            (local.set $sp (i32.and (i32.sub (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (local.set $tmp (i32.load (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2)))))
            (i32.store (i32.add (i32.const 0x11000) (i32.shl (i32.and (i32.sub (local.get $sp) (i32.const 1)) (i32.const 4095)) (i32.const 2))) (local.get $tmp))
            (br $done_op)
          ) ;; op 0x4b: PICK_IMM
            (local.set $tmp (i32.load (i32.add (i32.const 0x11000) (i32.shl (i32.and (i32.sub (local.get $sp) (i32.add (i32.and (local.get $imm) (i32.const 15)) (i32.const 1))) (i32.const 4095)) (i32.const 2)))))
            (i32.store (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2))) (local.get $tmp))
            (local.set $sp (i32.and (i32.add (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (br $done_op)
          ) ;; op 0x4c: STK_ADD
            (local.set $sp (i32.and (i32.sub (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (local.set $tmp (i32.load (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2)))))
            (local.set $sp (i32.and (i32.sub (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (local.set $tmp2 (i32.load (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2)))))
            (i32.store (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2))) (i32.add (local.get $tmp2) (local.get $tmp)))
            (local.set $sp (i32.and (i32.add (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (br $done_op)
          ) ;; op 0x4d: STK_SUB
            (local.set $sp (i32.and (i32.sub (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (local.set $tmp (i32.load (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2)))))
            (local.set $sp (i32.and (i32.sub (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (local.set $tmp2 (i32.load (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2)))))
            (i32.store (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2))) (i32.sub (local.get $tmp2) (local.get $tmp)))
            (local.set $sp (i32.and (i32.add (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (br $done_op)
          ) ;; op 0x4e: STK_MUL
            (local.set $sp (i32.and (i32.sub (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (local.set $tmp (i32.load (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2)))))
            (local.set $sp (i32.and (i32.sub (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (local.set $tmp2 (i32.load (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2)))))
            (i32.store (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2))) (i32.mul (local.get $tmp2) (local.get $tmp)))
            (local.set $sp (i32.and (i32.add (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (br $done_op)
          ) ;; op 0x4f: STK_XOR
            (local.set $sp (i32.and (i32.sub (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (local.set $tmp (i32.load (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2)))))
            (local.set $sp (i32.and (i32.sub (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (local.set $tmp2 (i32.load (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2)))))
            (i32.store (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2))) (i32.xor (local.get $tmp2) (local.get $tmp)))
            (local.set $sp (i32.and (i32.add (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (br $done_op)
          ) ;; op 0x50: STK_AND
            (local.set $sp (i32.and (i32.sub (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (local.set $tmp (i32.load (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2)))))
            (local.set $sp (i32.and (i32.sub (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (local.set $tmp2 (i32.load (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2)))))
            (i32.store (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2))) (i32.and (local.get $tmp2) (local.get $tmp)))
            (local.set $sp (i32.and (i32.add (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (br $done_op)
          ) ;; op 0x51: STK_OR
            (local.set $sp (i32.and (i32.sub (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (local.set $tmp (i32.load (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2)))))
            (local.set $sp (i32.and (i32.sub (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (local.set $tmp2 (i32.load (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2)))))
            (i32.store (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2))) (i32.or (local.get $tmp2) (local.get $tmp)))
            (local.set $sp (i32.and (i32.add (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (br $done_op)
          ) ;; op 0x52: STK_SHL
            (local.set $sp (i32.and (i32.sub (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (local.set $tmp (i32.load (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2)))))
            (local.set $sp (i32.and (i32.sub (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (local.set $tmp2 (i32.load (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2)))))
            (i32.store (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2))) (i32.shl (local.get $tmp2) (i32.and (local.get $tmp) (i32.const 31))))
            (local.set $sp (i32.and (i32.add (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (br $done_op)
          ) ;; op 0x53: STK_SHR_U
            (local.set $sp (i32.and (i32.sub (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (local.set $tmp (i32.load (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2)))))
            (local.set $sp (i32.and (i32.sub (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (local.set $tmp2 (i32.load (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2)))))
            (i32.store (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2))) (i32.shr_u (local.get $tmp2) (i32.and (local.get $tmp) (i32.const 31))))
            (local.set $sp (i32.and (i32.add (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (br $done_op)
          ) ;; op 0x54: STK_ROTL
            (local.set $sp (i32.and (i32.sub (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (local.set $tmp (i32.load (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2)))))
            (local.set $sp (i32.and (i32.sub (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (local.set $tmp2 (i32.load (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2)))))
            (i32.store (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2))) (i32.rotl (local.get $tmp2) (i32.and (local.get $tmp) (i32.const 31))))
            (local.set $sp (i32.and (i32.add (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (br $done_op)
          ) ;; op 0x55: STK_MIN
            (local.set $sp (i32.and (i32.sub (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (local.set $tmp (i32.load (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2)))))
            (local.set $sp (i32.and (i32.sub (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (local.set $tmp2 (i32.load (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2)))))
            (i32.store (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2))) (select (local.get $tmp2) (local.get $tmp) (i32.lt_s (local.get $tmp2) (local.get $tmp))))
            (local.set $sp (i32.and (i32.add (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (br $done_op)
          ) ;; op 0x56: STK_MAX
            (local.set $sp (i32.and (i32.sub (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (local.set $tmp (i32.load (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2)))))
            (local.set $sp (i32.and (i32.sub (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (local.set $tmp2 (i32.load (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2)))))
            (i32.store (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2))) (select (local.get $tmp2) (local.get $tmp) (i32.gt_s (local.get $tmp2) (local.get $tmp))))
            (local.set $sp (i32.and (i32.add (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (br $done_op)
          ) ;; op 0x57: STK_CMP_EQ
            (local.set $sp (i32.and (i32.sub (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (local.set $tmp (i32.load (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2)))))
            (local.set $sp (i32.and (i32.sub (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (local.set $tmp2 (i32.load (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2)))))
            (i32.store (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2))) (i32.eq (local.get $tmp2) (local.get $tmp)))
            (local.set $sp (i32.and (i32.add (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (br $done_op)
          ) ;; op 0x58: STK_CMP_LT_S
            (local.set $sp (i32.and (i32.sub (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (local.set $tmp (i32.load (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2)))))
            (local.set $sp (i32.and (i32.sub (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (local.set $tmp2 (i32.load (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2)))))
            (i32.store (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2))) (i32.lt_s (local.get $tmp2) (local.get $tmp)))
            (local.set $sp (i32.and (i32.add (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (br $done_op)
          ) ;; op 0x59: STK_CMP_LT_U
            (local.set $sp (i32.and (i32.sub (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (local.set $tmp (i32.load (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2)))))
            (local.set $sp (i32.and (i32.sub (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (local.set $tmp2 (i32.load (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2)))))
            (i32.store (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2))) (i32.lt_u (local.get $tmp2) (local.get $tmp)))
            (local.set $sp (i32.and (i32.add (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (br $done_op)
          ) ;; op 0x5a: STK_NEG
            (i32.store (i32.add (i32.const 0x11000) (i32.shl (i32.and (i32.sub (local.get $sp) (i32.const 1)) (i32.const 4095)) (i32.const 2))) (i32.sub (i32.const 0) (i32.load (i32.add (i32.const 0x11000) (i32.shl (i32.and (i32.sub (local.get $sp) (i32.const 1)) (i32.const 4095)) (i32.const 2))))))
            (br $done_op)
          ) ;; op 0x5b: STK_POPCNT
            (i32.store (i32.add (i32.const 0x11000) (i32.shl (i32.and (i32.sub (local.get $sp) (i32.const 1)) (i32.const 4095)) (i32.const 2))) (i32.popcnt (i32.load (i32.add (i32.const 0x11000) (i32.shl (i32.and (i32.sub (local.get $sp) (i32.const 1)) (i32.const 4095)) (i32.const 2))))))
            (br $done_op)
          ) ;; op 0x5c: STK_DEPTH
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (local.get $sp))
            (br $done_op)
          ) ;; op 0x5d: STK_FOLD4
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.xor (i32.add (i32.load (i32.add (i32.const 0x11000) (i32.shl (i32.and (i32.sub (local.get $sp) (i32.const 1)) (i32.const 4095)) (i32.const 2)))) (i32.load (i32.add (i32.const 0x11000) (i32.shl (i32.and (i32.sub (local.get $sp) (i32.const 2)) (i32.const 4095)) (i32.const 2))))) (i32.add (i32.load (i32.add (i32.const 0x11000) (i32.shl (i32.and (i32.sub (local.get $sp) (i32.const 3)) (i32.const 4095)) (i32.const 2)))) (i32.load (i32.add (i32.const 0x11000) (i32.shl (i32.and (i32.sub (local.get $sp) (i32.const 4)) (i32.const 4095)) (i32.const 2)))))))
            (br $done_op)
          ) ;; op 0x5e: STK_SUM_TOP
            (i32.store (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2))) (i32.add (i32.load (i32.add (i32.const 0x11000) (i32.shl (i32.and (i32.sub (local.get $sp) (i32.const 1)) (i32.const 4095)) (i32.const 2)))) (local.get $v1)))
            (local.set $sp (i32.and (i32.add (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (br $done_op)
          ) ;; op 0x5f: STK_SWAP_REG
            (local.set $tmp (i32.load (i32.add (i32.const 0x11000) (i32.shl (i32.and (i32.sub (local.get $sp) (i32.const 1)) (i32.const 4095)) (i32.const 2)))))
            (i32.store (i32.add (i32.const 0x11000) (i32.shl (i32.and (i32.sub (local.get $sp) (i32.const 1)) (i32.const 4095)) (i32.const 2))) (local.get $v1))
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (local.get $tmp))
            (br $done_op)
          ) ;; op 0x60: LD32_IMM
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.load (i32.add (i32.const 0x18000) (i32.and (i32.add (local.get $v1) (i32.shl (local.get $imm) (i32.const 2))) (i32.const 0xfffc)))))
            (br $done_op)
          ) ;; op 0x61: ST32_IMM
            (i32.store (i32.add (i32.const 0x18000) (i32.and (i32.add (local.get $v1) (i32.shl (local.get $imm) (i32.const 2))) (i32.const 0xfffc))) (local.get $v2))
            (br $done_op)
          ) ;; op 0x62: LD32_IDX
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.load (i32.add (i32.const 0x18000) (i32.and (i32.add (local.get $v1) (local.get $v2)) (i32.const 0xfffc)))))
            (br $done_op)
          ) ;; op 0x63: ST32_IDX
            (i32.store (i32.add (i32.const 0x18000) (i32.and (i32.add (local.get $v1) (local.get $v2)) (i32.const 0xfffc))) (i32.load (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2)))))
            (br $done_op)
          ) ;; op 0x64: LD8U_IMM
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.load8_u (i32.add (i32.const 0x18000) (i32.and (i32.add (local.get $v1) (i32.shl (local.get $imm) (i32.const 2))) (i32.const 0xffff)))))
            (br $done_op)
          ) ;; op 0x65: ST8_IMM
            (i32.store8 (i32.add (i32.const 0x18000) (i32.and (i32.add (local.get $v1) (i32.shl (local.get $imm) (i32.const 2))) (i32.const 0xffff))) (local.get $v2))
            (br $done_op)
          ) ;; op 0x66: LD8S_IMM
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.load8_s (i32.add (i32.const 0x18000) (i32.and (i32.add (local.get $v1) (i32.shl (local.get $imm) (i32.const 2))) (i32.const 0xffff)))))
            (br $done_op)
          ) ;; op 0x67: LD16U_IMM
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.load16_u (i32.add (i32.const 0x18000) (i32.and (i32.add (local.get $v1) (i32.shl (local.get $imm) (i32.const 2))) (i32.const 0xfffe)))))
            (br $done_op)
          ) ;; op 0x68: ST16_IMM
            (i32.store16 (i32.add (i32.const 0x18000) (i32.and (i32.add (local.get $v1) (i32.shl (local.get $imm) (i32.const 2))) (i32.const 0xfffe))) (local.get $v2))
            (br $done_op)
          ) ;; op 0x69: LD16S_IMM
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.load16_s (i32.add (i32.const 0x18000) (i32.and (i32.add (local.get $v1) (i32.shl (local.get $imm) (i32.const 2))) (i32.const 0xfffe)))))
            (br $done_op)
          ) ;; op 0x6a: LD32_POSTINC
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.load (i32.add (i32.const 0x18000) (i32.and (local.get $v1) (i32.const 0xfffc)))))
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rs1) (i32.const 2))) (i32.add (local.get $v1) (i32.const 4)))
            (br $done_op)
          ) ;; op 0x6b: ST32_POSTINC
            (i32.store (i32.add (i32.const 0x18000) (i32.and (local.get $v1) (i32.const 0xfffc))) (local.get $v2))
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rs1) (i32.const 2))) (i32.add (local.get $v1) (i32.const 4)))
            (br $done_op)
          ) ;; op 0x6c: MEM_SWAP
            (local.set $tmp (i32.load (i32.add (i32.const 0x18000) (i32.and (i32.add (local.get $v1) (i32.shl (local.get $imm) (i32.const 2))) (i32.const 0xfffc)))))
            (i32.store (i32.add (i32.const 0x18000) (i32.and (i32.add (local.get $v1) (i32.shl (local.get $imm) (i32.const 2))) (i32.const 0xfffc))) (local.get $v2))
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (local.get $tmp))
            (br $done_op)
          ) ;; op 0x6d: MEM_ADD
            (local.set $tmp (i32.add (i32.load (i32.add (i32.const 0x18000) (i32.and (i32.add (local.get $v1) (i32.shl (local.get $imm) (i32.const 2))) (i32.const 0xfffc)))) (local.get $v2)))
            (i32.store (i32.add (i32.const 0x18000) (i32.and (i32.add (local.get $v1) (i32.shl (local.get $imm) (i32.const 2))) (i32.const 0xfffc))) (local.get $tmp))
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (local.get $tmp))
            (br $done_op)
          ) ;; op 0x6e: MEM_XOR
            (local.set $tmp (i32.xor (i32.load (i32.add (i32.const 0x18000) (i32.and (i32.add (local.get $v1) (i32.shl (local.get $imm) (i32.const 2))) (i32.const 0xfffc)))) (local.get $v2)))
            (i32.store (i32.add (i32.const 0x18000) (i32.and (i32.add (local.get $v1) (i32.shl (local.get $imm) (i32.const 2))) (i32.const 0xfffc))) (local.get $tmp))
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (local.get $tmp))
            (br $done_op)
          ) ;; op 0x6f: MEM_MAX
            (local.set $tmp (i32.load (i32.add (i32.const 0x18000) (i32.and (i32.add (local.get $v1) (i32.shl (local.get $imm) (i32.const 2))) (i32.const 0xfffc)))))
            (local.set $tmp (select (local.get $tmp) (local.get $v2) (i32.gt_u (local.get $tmp) (local.get $v2))))
            (i32.store (i32.add (i32.const 0x18000) (i32.and (i32.add (local.get $v1) (i32.shl (local.get $imm) (i32.const 2))) (i32.const 0xfffc))) (local.get $tmp))
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (local.get $tmp))
            (br $done_op)
          ) ;; op 0x70: MEM_MIN
            (local.set $tmp (i32.load (i32.add (i32.const 0x18000) (i32.and (i32.add (local.get $v1) (i32.shl (local.get $imm) (i32.const 2))) (i32.const 0xfffc)))))
            (local.set $tmp (select (local.get $tmp) (local.get $v2) (i32.lt_u (local.get $tmp) (local.get $v2))))
            (i32.store (i32.add (i32.const 0x18000) (i32.and (i32.add (local.get $v1) (i32.shl (local.get $imm) (i32.const 2))) (i32.const 0xfffc))) (local.get $tmp))
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (local.get $tmp))
            (br $done_op)
          ) ;; op 0x71: SBOX_SUB
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.or
              (i32.load8_u (i32.add (i32.const 0x18000) (i32.and (i32.and (local.get $v1) (i32.const 0xff)) (i32.const 0xffff))))
              (i32.shl (i32.load8_u (i32.add (i32.const 0x18000) (i32.and (i32.and (i32.shr_u (local.get $v1) (i32.const 8)) (i32.const 0xff)) (i32.const 0xffff)))) (i32.const 8))))
            (br $done_op)
          ) ;; op 0x72: MEM_HASH4
            (local.set $tmp (i32.xor (i32.load (i32.add (i32.const 0x18000) (i32.and (i32.add (local.get $v1) (i32.shl (local.get $imm) (i32.const 2))) (i32.const 0xfffc)))) (i32.load (i32.add (i32.const 0x18000) (i32.and (i32.add (i32.add (local.get $v1) (i32.shl (local.get $imm) (i32.const 2))) (i32.const 4)) (i32.const 0xfffc))))))
            (local.set $tmp (i32.mul (i32.xor (local.get $tmp) (i32.load (i32.add (i32.const 0x18000) (i32.and (i32.add (i32.add (local.get $v1) (i32.shl (local.get $imm) (i32.const 2))) (i32.const 8)) (i32.const 0xfffc))))) (i32.const 16777619)))
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.xor (local.get $tmp) (i32.load (i32.add (i32.const 0x18000) (i32.and (i32.add (i32.add (local.get $v1) (i32.shl (local.get $imm) (i32.const 2))) (i32.const 12)) (i32.const 0xfffc))))))
            (br $done_op)
          ) ;; op 0x73: MEM_HASH8
            (local.set $tmp (i32.add (i32.load (i32.add (i32.const 0x18000) (i32.and (i32.add (local.get $v1) (i32.shl (local.get $imm) (i32.const 2))) (i32.const 0xfffc)))) (i32.load (i32.add (i32.const 0x18000) (i32.and (i32.add (i32.add (local.get $v1) (i32.shl (local.get $imm) (i32.const 2))) (i32.const 16)) (i32.const 0xfffc))))))
            (local.set $tmp (i32.rotl (i32.xor (local.get $tmp) (i32.load (i32.add (i32.const 0x18000) (i32.and (i32.add (i32.add (local.get $v1) (i32.shl (local.get $imm) (i32.const 2))) (i32.const 20)) (i32.const 0xfffc))))) (i32.const 7)))
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.add (local.get $tmp) (i32.load (i32.add (i32.const 0x18000) (i32.and (i32.add (i32.add (local.get $v1) (i32.shl (local.get $imm) (i32.const 2))) (i32.const 28)) (i32.const 0xfffc))))))
            (br $done_op)
          ) ;; op 0x74: MEM_COPY4
            (i32.store (i32.add (i32.const 0x18000) (i32.and (local.get $v2) (i32.const 0xfffc))) (i32.load (i32.add (i32.const 0x18000) (i32.and (local.get $v1) (i32.const 0xfffc)))))
            (i32.store (i32.add (i32.const 0x18000) (i32.and (i32.add (local.get $v2) (i32.const 4)) (i32.const 0xfffc))) (i32.load (i32.add (i32.const 0x18000) (i32.and (i32.add (local.get $v1) (i32.const 4)) (i32.const 0xfffc)))))
            (br $done_op)
          ) ;; op 0x75: MEM_XOR4
            (i32.store (i32.add (i32.const 0x18000) (i32.and (local.get $v2) (i32.const 0xfffc))) (i32.xor (i32.load (i32.add (i32.const 0x18000) (i32.and (local.get $v2) (i32.const 0xfffc)))) (i32.load (i32.add (i32.const 0x18000) (i32.and (local.get $v1) (i32.const 0xfffc))))))
            (i32.store (i32.add (i32.const 0x18000) (i32.and (i32.add (local.get $v2) (i32.const 4)) (i32.const 0xfffc))) (i32.xor (i32.load (i32.add (i32.const 0x18000) (i32.and (i32.add (local.get $v2) (i32.const 4)) (i32.const 0xfffc)))) (i32.load (i32.add (i32.const 0x18000) (i32.and (i32.add (local.get $v1) (i32.const 4)) (i32.const 0xfffc))))))
            (br $done_op)
          ) ;; op 0x76: RING_PUSH
            (i32.store (i32.add (i32.const 0x18000) (i32.and (i32.shl (local.get $dfa_state) (i32.const 2)) (i32.const 0xfffc))) (local.get $v1))
            (local.set $dfa_state (i32.and (i32.add (local.get $dfa_state) (i32.const 1)) (i32.const 255)))
            (br $done_op)
          ) ;; op 0x77: RING_POP
            (local.set $dfa_state (i32.and (i32.sub (local.get $dfa_state) (i32.const 1)) (i32.const 255)))
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.load (i32.add (i32.const 0x18000) (i32.and (i32.shl (local.get $dfa_state) (i32.const 2)) (i32.const 0xfffc)))))
            (br $done_op)
          ) ;; op 0x78: HIST_INC
            (local.set $tmp (i32.add (i32.const 0x18000) (i32.and (i32.shl (i32.and (local.get $v1) (i32.const 255)) (i32.const 2)) (i32.const 0xfffc))))
            (i32.store (local.get $tmp) (i32.add (i32.load (local.get $tmp)) (i32.const 1)))
            (br $done_op)
          ) ;; op 0x79: MEM_CRC4
            (local.set $tmp (i32.load (i32.add (i32.const 0x18000) (i32.and (i32.add (local.get $v1) (i32.shl (local.get $imm) (i32.const 2))) (i32.const 0xfffc)))))
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.xor (i32.shr_u (local.get $tmp) (i32.const 1)) (select (i32.const 0xedb88320) (i32.const 0) (i32.and (local.get $tmp) (i32.const 1)))))
            (br $done_op)
          ) ;; op 0x7a: LD64_LO
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.wrap_i64 (i64.load (i32.add (i32.const 0x18000) (i32.and (i32.and (local.get $v1) (i32.const 0xfff8)) (i32.const 0xfffc))))))
            (br $done_op)
          ) ;; op 0x7b: LD64_HI
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.wrap_i64 (i64.shr_u (i64.load (i32.add (i32.const 0x18000) (i32.and (i32.and (local.get $v1) (i32.const 0xfff8)) (i32.const 0xfffc)))) (i64.const 32))))
            (br $done_op)
          ) ;; op 0x7c: ST64_PAIR
            (i64.store (i32.add (i32.const 0x18000) (i32.and (i32.and (local.get $v1) (i32.const 0xfff8)) (i32.const 0xfffc))) (i64.or (i64.extend_i32_u (local.get $v2)) (i64.shl (i64.extend_i32_u (i32.load (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))))) (i64.const 32))))
            (br $done_op)
          ) ;; op 0x7d: MEM_GATHER_XOR
            (local.set $tmp (i32.load (i32.add (i32.const 0x18000) (i32.and (local.get $v1) (i32.const 0xfffc)))))
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.xor (local.get $v2) (i32.load (i32.add (i32.const 0x18000) (i32.and (local.get $tmp) (i32.const 0xfffc))))))
            (br $done_op)
          ) ;; op 0x7e: MEM_SCATTER_ADD
            (local.set $tmp (i32.add (i32.const 0x18000) (i32.and (i32.load (i32.add (i32.const 0x18000) (i32.and (local.get $v1) (i32.const 0xfffc)))) (i32.const 0xfffc))))
            (i32.store (local.get $tmp) (i32.add (i32.load (local.get $tmp)) (local.get $v2)))
            (br $done_op)
          ) ;; op 0x7f: MEM_ROTATE_WORD
            (local.set $tmp (i32.rotl (i32.load (i32.add (i32.const 0x18000) (i32.and (i32.add (local.get $v1) (i32.shl (local.get $imm) (i32.const 2))) (i32.const 0xfffc)))) (i32.and (local.get $v2) (i32.const 31))))
            (i32.store (i32.add (i32.const 0x18000) (i32.and (i32.add (local.get $v1) (i32.shl (local.get $imm) (i32.const 2))) (i32.const 0xfffc))) (local.get $tmp))
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (local.get $tmp))
            (br $done_op)
          ) ;; op 0x80: NOP_TRACE
            (local.set $acc64 (i64.xor (local.get $acc64) (i64.extend_i32_u (local.get $pc))))
            (br $done_op)
          ) ;; op 0x81: SKIP_Z
            (if (i32.eqz (i32.and (local.get $v1) (i32.const 3))) (then (local.set $pc (i32.add (local.get $pc) (i32.const 1)))))
            (br $done_op)
          ) ;; op 0x82: SKIP_NZ
            (if (i32.ne (i32.and (local.get $v1) (i32.const 3)) (i32.const 0)) (then (local.set $pc (i32.add (local.get $pc) (i32.const 1)))))
            (br $done_op)
          ) ;; op 0x83: SKIP_LT_S
            (if (i32.lt_s (local.get $v1) (local.get $v2)) (then (local.set $pc (i32.add (local.get $pc) (i32.const 1)))))
            (br $done_op)
          ) ;; op 0x84: SKIP_GE_S
            (if (i32.ge_s (local.get $v1) (local.get $v2)) (then (local.set $pc (i32.add (local.get $pc) (i32.const 1)))))
            (br $done_op)
          ) ;; op 0x85: SKIP_EQ
            (if (i32.eq (i32.and (local.get $v1) (i32.const 7)) (i32.and (local.get $v2) (i32.const 7))) (then (local.set $pc (i32.add (local.get $pc) (i32.const 1)))))
            (br $done_op)
          ) ;; op 0x86: SKIP_NE
            (if (i32.ne (i32.and (local.get $v1) (i32.const 7)) (i32.and (local.get $v2) (i32.const 7))) (then (local.set $pc (i32.add (local.get $pc) (i32.const 1)))))
            (br $done_op)
          ) ;; op 0x87: SKIP_BIT0
            (if (i32.and (local.get $v1) (i32.const 1)) (then (local.set $pc (i32.add (local.get $pc) (i32.const 1)))))
            (br $done_op)
          ) ;; op 0x88: SKIP_BIT31
            (if (i32.lt_s (local.get $v1) (i32.const 0)) (then (local.set $pc (i32.add (local.get $pc) (i32.const 1)))))
            (br $done_op)
          ) ;; op 0x89: BR_FWD_SMALL
            (local.set $pc (i32.add (local.get $pc) (i32.and (local.get $imm) (i32.const 3))))
            (br $done_op)
          ) ;; op 0x8a: BR_IF_Z_FWD
            (if (i32.eqz (i32.and (local.get $v1) (i32.const 7))) (then (local.set $pc (i32.add (local.get $pc) (i32.and (local.get $imm) (i32.const 3))))))
            (br $done_op)
          ) ;; op 0x8b: BR_IF_NZ_FWD
            (if (i32.ne (i32.and (local.get $v1) (i32.const 7)) (i32.const 0)) (then (local.set $pc (i32.add (local.get $pc) (i32.and (local.get $imm) (i32.const 3))))))
            (br $done_op)
          ) ;; op 0x8c: CALL_FRAME
            (if (i32.lt_u (local.get $csp) (i32.const 64))
              (then
                (i32.store (i32.add (i32.const 0x15000) (i32.shl (local.get $csp) (i32.const 2))) (local.get $pc))
                (local.set $csp (i32.add (local.get $csp) (i32.const 1)))
                (local.set $acc64 (i64.add (local.get $acc64) (i64.extend_i32_u (local.get $imm))))
              )
            )
            (br $done_op)
          ) ;; op 0x8d: RET_FRAME
            (if (i32.gt_u (local.get $csp) (i32.const 0))
              (then
                (local.set $csp (i32.sub (local.get $csp) (i32.const 1)))
                (local.set $tmp (i32.load (i32.add (i32.const 0x15000) (i32.shl (local.get $csp) (i32.const 2)))))
                (local.set $acc64 (i64.xor (local.get $acc64) (i64.extend_i32_u (local.get $tmp))))
              )
            )
            (br $done_op)
          ) ;; op 0x8e: LOOP_DEC_REG
            (local.set $tmp (i32.sub (local.get $v1) (i32.const 1)))
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rs1) (i32.const 2))) (local.get $tmp))
            (if (i32.gt_s (local.get $tmp) (i32.const 0)) (then (if (i32.gt_u (local.get $pc) (local.get $imm)) (then (local.set $pc (i32.sub (local.get $pc) (local.get $imm)))))))
            (br $done_op)
          ) ;; op 0x8f: INNER_BRTABLE_16
            (block $sub_done
              (block $s15 (block $s14 (block $s13 (block $s12
              (block $s11 (block $s10 (block $s9  (block $s8
              (block $s7  (block $s6  (block $s5  (block $s4
              (block $s3  (block $s2  (block $s1  (block $s0
              (block $sd
                (br_table $s0 $s1 $s2 $s3 $s4 $s5 $s6 $s7 $s8 $s9 $s10 $s11 $s12 $s13 $s14 $s15 $sd
                  (i32.and (i32.xor (local.get $v1) (local.get $imm)) (i32.const 31)))
              )
                (local.set $tmp (i32.xor (local.get $v1) (i32.const 0x55aa33cc))) (br $sub_done))
                (local.set $tmp (i32.add (local.get $v1) (local.get $v2))) (br $sub_done))
                (local.set $tmp (i32.sub (local.get $v1) (local.get $v2))) (br $sub_done))
                (local.set $tmp (i32.xor (local.get $v1) (local.get $v2))) (br $sub_done))
                (local.set $tmp (i32.mul (local.get $v1) (i32.const 33))) (br $sub_done))
                (local.set $tmp (i32.rotl (local.get $v1) (i32.const 5))) (br $sub_done))
                (local.set $tmp (i32.rotr (local.get $v1) (i32.const 7))) (br $sub_done))
                (local.set $tmp (i32.or (local.get $v1) (local.get $v2))) (br $sub_done))
                (local.set $tmp (i32.and (local.get $v1) (local.get $v2))) (br $sub_done))
                (local.set $tmp (i32.add (local.get $v1) (i32.const 0x12345))) (br $sub_done))
                (local.set $tmp (i32.sub (local.get $v2) (local.get $v1))) (br $sub_done))
                (local.set $tmp (i32.xor (local.get $v1) (i32.shr_u (local.get $v2) (i32.const 3)))) (br $sub_done))
                (local.set $tmp (i32.add (i32.popcnt (local.get $v1)) (local.get $v2))) (br $sub_done))
                (local.set $tmp (i32.add (i32.clz (local.get $v1)) (local.get $v2))) (br $sub_done))
                (local.set $tmp (i32.mul (local.get $v1) (i32.const 0x45d9f3b))) (br $sub_done))
                (local.set $tmp (i32.xor (local.get $v1) (i32.shl (local.get $v2) (i32.const 2)))) (br $sub_done))
                (local.set $tmp (i32.rotr (i32.xor (local.get $v1) (local.get $v2)) (i32.const 11)))
            )
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (local.get $tmp))
            (br $done_op)
          ) ;; op 0x90: INNER_BRTABLE_8
            (block $sub8_done
              (block $t7 (block $t6 (block $t5 (block $t4
              (block $t3 (block $t2 (block $t1 (block $t0
              (block $td
                (br_table $t0 $t1 $t2 $t3 $t4 $t5 $t6 $t7 $td (i32.and (local.get $v2) (i32.const 15)))
              )
                (local.set $tmp (i32.xor (local.get $v1) (i32.const 0xdeadbeef))) (br $sub8_done))
                (local.set $tmp (i32.add (local.get $v1) (i32.const 17))) (br $sub8_done))
                (local.set $tmp (i32.sub (local.get $v1) (i32.const 29))) (br $sub8_done))
                (local.set $tmp (i32.rotl (local.get $v1) (i32.const 13))) (br $sub8_done))
                (local.set $tmp (i32.rotr (local.get $v1) (i32.const 19))) (br $sub8_done))
                (local.set $tmp (i32.mul (local.get $v1) (i32.const 65599))) (br $sub8_done))
                (local.set $tmp (i32.xor (local.get $v1) (i32.const 0xa5a5a5a5))) (br $sub8_done))
                (local.set $tmp (i32.add (local.get $v1) (i32.shr_u (local.get $v1) (i32.const 4)))) (br $sub8_done))
                (local.set $tmp (i32.xor (local.get $v1) (i32.shl (local.get $v1) (i32.const 7))))
            )
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (local.get $tmp))
            (br $done_op)
          ) ;; op 0x91: CMP_FLAGS
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.or (i32.eq (local.get $v1) (local.get $v2)) (i32.or (i32.shl (i32.lt_s (local.get $v1) (local.get $v2)) (i32.const 1)) (i32.shl (i32.lt_u (local.get $v1) (local.get $v2)) (i32.const 2)))))
            (br $done_op)
          ) ;; op 0x92: SELECT_REG
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (select (local.get $v1) (local.get $v2) (i32.and (i32.load (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2)))) (i32.const 1))))
            (br $done_op)
          ) ;; op 0x93: SELECT_IMM
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (select (local.get $v1) (local.get $imm) (i32.gt_u (local.get $v2) (local.get $v1))))
            (br $done_op)
          ) ;; op 0x94: PRED_ADD
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (select (i32.add (local.get $v1) (local.get $v2)) (local.get $v1) (i32.and (local.get $imm) (i32.const 1))))
            (br $done_op)
          ) ;; op 0x95: PRED_XOR
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (select (i32.xor (local.get $v1) (local.get $v2)) (local.get $v2) (i32.and (local.get $v1) (i32.const 2))))
            (br $done_op)
          ) ;; op 0x96: CLAMP_U16
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (select (i32.const 65535) (local.get $v1) (i32.gt_u (local.get $v1) (i32.const 65535))))
            (br $done_op)
          ) ;; op 0x97: WRAP_MOD
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.rem_u (local.get $v1) (i32.add (i32.and (local.get $imm) (i32.const 255)) (i32.const 1))))
            (br $done_op)
          ) ;; op 0x98: MIX_PC_REG
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.xor (local.get $v1) (i32.mul (local.get $pc) (i32.const 2654435761))))
            (br $done_op)
          ) ;; op 0x99: FRAME_DEPTH
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.add (local.get $csp) (local.get $sp)))
            (br $done_op)
          ) ;; op 0x9a: ACC_TRACE
            (local.set $acc64 (i64.mul (i64.xor (local.get $acc64) (i64.extend_i32_u (local.get $v1))) (i64.const 0x100000001b3)))
            (br $done_op)
          ) ;; op 0x9b: ACC_FOLD_REG
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.xor (i32.wrap_i64 (local.get $acc64)) (i32.wrap_i64 (i64.shr_u (local.get $acc64) (i64.const 32)))))
            (br $done_op)
          ) ;; op 0x9c: BIT_EXTRACT
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.and (i32.shr_u (local.get $v1) (i32.and (local.get $imm) (i32.const 15))) (i32.const 0xff)))
            (br $done_op)
          ) ;; op 0x9d: BIT_DEPOSIT
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.or (i32.and (local.get $v1) (i32.const 0xffff00ff)) (i32.shl (i32.and (local.get $v2) (i32.const 0xff)) (i32.const 8))))
            (br $done_op)
          ) ;; op 0x9e: CASCADE_SEL
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (select (select (local.get $v1) (local.get $v2) (i32.lt_u (local.get $v1) (local.get $v2))) (local.get $imm) (i32.and (local.get $v1) (i32.const 4))))
            (br $done_op)
          ) ;; op 0x9f: BARRIER_MIX
            (local.set $acc64 (i64.rotl (i64.xor (local.get $acc64) (i64.extend_i32_u (i32.add (local.get $v1) (local.get $v2)))) (i64.const 13)))
            (br $done_op)
          ) ;; op 0xa0: W_PACK_R
            (i64.store (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rd) (i32.const 7)) (i32.const 3))) (i64.or (i64.extend_i32_u (local.get $v1)) (i64.shl (i64.extend_i32_u (local.get $v2)) (i64.const 32))))
            (br $done_op)
          ) ;; op 0xa1: W_UNPACK_LO
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.wrap_i64 (i64.load (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3))))))
            (br $done_op)
          ) ;; op 0xa2: W_UNPACK_HI
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.wrap_i64 (i64.shr_u (i64.load (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3)))) (i64.const 32))))
            (br $done_op)
          ) ;; op 0xa3: W_ADD
            (i64.store (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rd) (i32.const 7)) (i32.const 3))) (i64.add (i64.load (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3)))) (i64.load (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rs2) (i32.const 7)) (i32.const 3))))))
            (br $done_op)
          ) ;; op 0xa4: W_SUB
            (i64.store (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rd) (i32.const 7)) (i32.const 3))) (i64.sub (i64.load (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3)))) (i64.load (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rs2) (i32.const 7)) (i32.const 3))))))
            (br $done_op)
          ) ;; op 0xa5: W_XOR
            (i64.store (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rd) (i32.const 7)) (i32.const 3))) (i64.xor (i64.load (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3)))) (i64.load (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rs2) (i32.const 7)) (i32.const 3))))))
            (br $done_op)
          ) ;; op 0xa6: W_AND
            (i64.store (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rd) (i32.const 7)) (i32.const 3))) (i64.and (i64.load (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3)))) (i64.load (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rs2) (i32.const 7)) (i32.const 3))))))
            (br $done_op)
          ) ;; op 0xa7: W_OR
            (i64.store (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rd) (i32.const 7)) (i32.const 3))) (i64.or (i64.load (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3)))) (i64.load (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rs2) (i32.const 7)) (i32.const 3))))))
            (br $done_op)
          ) ;; op 0xa8: W_MUL
            (i64.store (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rd) (i32.const 7)) (i32.const 3))) (i64.mul (i64.load (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3)))) (i64.or (i64.load (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rs2) (i32.const 7)) (i32.const 3)))) (i64.const 1))))
            (br $done_op)
          ) ;; op 0xa9: W_SHL
            (i64.store (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rd) (i32.const 7)) (i32.const 3))) (i64.shl (i64.load (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3)))) (i64.extend_i32_u (i32.and (local.get $imm) (i32.const 63)))))
            (br $done_op)
          ) ;; op 0xaa: W_SHR_U
            (i64.store (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rd) (i32.const 7)) (i32.const 3))) (i64.shr_u (i64.load (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3)))) (i64.extend_i32_u (i32.and (local.get $imm) (i32.const 63)))))
            (br $done_op)
          ) ;; op 0xab: W_ROTL
            (i64.store (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rd) (i32.const 7)) (i32.const 3))) (i64.rotl (i64.load (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3)))) (i64.extend_i32_u (i32.and (local.get $imm) (i32.const 63)))))
            (br $done_op)
          ) ;; op 0xac: W_ROTR
            (i64.store (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rd) (i32.const 7)) (i32.const 3))) (i64.rotr (i64.load (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3)))) (i64.extend_i32_u (i32.and (local.get $imm) (i32.const 63)))))
            (br $done_op)
          ) ;; op 0xad: W_CLZ
            (i64.store (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rd) (i32.const 7)) (i32.const 3))) (i64.add (i64.clz (i64.load (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3))))) (i64.load (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rs2) (i32.const 7)) (i32.const 3))))))
            (br $done_op)
          ) ;; op 0xae: W_POPCNT
            (i64.store (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rd) (i32.const 7)) (i32.const 3))) (i64.xor (i64.popcnt (i64.load (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3))))) (i64.load (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rs2) (i32.const 7)) (i32.const 3))))))
            (br $done_op)
          ) ;; op 0xaf: W_FNV_STEP
            (i64.store (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rd) (i32.const 7)) (i32.const 3))) (i64.mul (i64.xor (i64.load (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3)))) (i64.load (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rs2) (i32.const 7)) (i32.const 3))))) (i64.const 0x100000001b3)))
            (br $done_op)
          ) ;; op 0xb0: W_SPLITMIX
            (local.set $w1 (i64.add (i64.load (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3)))) (i64.const 0x9e3779b97f4a7c15)))
            (local.set $w1 (i64.mul (i64.xor (local.get $w1) (i64.shr_u (local.get $w1) (i64.const 30))) (i64.const 0xbf58476d1ce4e5b9)))
            (local.set $w1 (i64.mul (i64.xor (local.get $w1) (i64.shr_u (local.get $w1) (i64.const 27))) (i64.const 0x94d049bb133111eb)))
            (i64.store (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rd) (i32.const 7)) (i32.const 3))) (i64.xor (local.get $w1) (i64.shr_u (local.get $w1) (i64.const 31))))
            (br $done_op)
          ) ;; op 0xb1: W_ARX_QROUND
            (local.set $w1 (i64.add (i64.load (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3)))) (i64.load (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rs2) (i32.const 7)) (i32.const 3))))))
            (local.set $w2 (i64.rotl (i64.xor (i64.load (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rs2) (i32.const 7)) (i32.const 3)))) (local.get $w1)) (i64.const 16)))
            (local.set $w1 (i64.add (local.get $w1) (local.get $w2)))
            (i64.store (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rd) (i32.const 7)) (i32.const 3))) (i64.rotl (i64.xor (local.get $w1) (local.get $w2)) (i64.const 32)))
            (br $done_op)
          ) ;; op 0xb2: W_SIP_STEP
            (local.set $w1 (i64.add (i64.load (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3)))) (i64.load (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rs2) (i32.const 7)) (i32.const 3))))))
            (local.set $w2 (i64.xor (i64.rotl (i64.load (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rs2) (i32.const 7)) (i32.const 3)))) (i64.const 13)) (local.get $w1)))
            (i64.store (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rd) (i32.const 7)) (i32.const 3))) (i64.rotl (local.get $w1) (i64.const 32)))
            (i64.store (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rs2) (i32.const 7)) (i32.const 3))) (local.get $w2))
            (br $done_op)
          ) ;; op 0xb3: W_XTEA_STEP
            (local.set $w1 (i64.load (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3)))))
            (local.set $w2 (i64.xor (i64.shl (local.get $w1) (i64.const 4)) (i64.shr_u (local.get $w1) (i64.const 5))))
            (i64.store (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rd) (i32.const 7)) (i32.const 3))) (i64.add (i64.load (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rd) (i32.const 7)) (i32.const 3)))) (i64.xor (i64.add (local.get $w2) (local.get $w1)) (i64.extend_i32_u (local.get $imm)))))
            (br $done_op)
          ) ;; op 0xb4: W_FEISTEL_L
            (i64.store (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rd) (i32.const 7)) (i32.const 3))) (i64.xor (i64.load (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3)))) (i64.mul (i64.rotl (i64.load (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rs2) (i32.const 7)) (i32.const 3)))) (i64.const 17)) (i64.const 0x9e3779b185ebca87))))
            (br $done_op)
          ) ;; op 0xb5: W_FEISTEL_R
            (i64.store (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rd) (i32.const 7)) (i32.const 3))) (i64.xor (i64.load (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rs2) (i32.const 7)) (i32.const 3)))) (i64.mul (i64.rotr (i64.load (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3)))) (i64.const 23)) (i64.const 0xc2b2ae3d27d4eb4f))))
            (br $done_op)
          ) ;; op 0xb6: W_FOLD32
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.xor (i32.wrap_i64 (i64.load (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3))))) (i32.wrap_i64 (i64.shr_u (i64.load (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3)))) (i64.const 32)))))
            (br $done_op)
          ) ;; op 0xb7: W_SWAP_HALVES
            (i64.store (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rd) (i32.const 7)) (i32.const 3))) (i64.rotl (i64.load (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3)))) (i64.const 32)))
            (br $done_op)
          ) ;; op 0xb8: W_MIN_U
            (i64.store (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rd) (i32.const 7)) (i32.const 3))) (select (i64.load (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3)))) (i64.load (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rs2) (i32.const 7)) (i32.const 3)))) (i64.lt_u (i64.load (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3)))) (i64.load (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rs2) (i32.const 7)) (i32.const 3)))))))
            (br $done_op)
          ) ;; op 0xb9: W_MAX_U
            (i64.store (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rd) (i32.const 7)) (i32.const 3))) (select (i64.load (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3)))) (i64.load (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rs2) (i32.const 7)) (i32.const 3)))) (i64.gt_u (i64.load (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3)))) (i64.load (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rs2) (i32.const 7)) (i32.const 3)))))))
            (br $done_op)
          ) ;; op 0xba: W_ADD_IMM
            (i64.store (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rd) (i32.const 7)) (i32.const 3))) (i64.add (i64.load (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3)))) (i64.extend_i32_u (local.get $imm))))
            (br $done_op)
          ) ;; op 0xbb: W_MUL_IMM
            (i64.store (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rd) (i32.const 7)) (i32.const 3))) (i64.mul (i64.load (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3)))) (i64.or (i64.extend_i32_u (local.get $imm)) (i64.const 1))))
            (br $done_op)
          ) ;; op 0xbc: W_XOR_IMM
            (i64.store (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rd) (i32.const 7)) (i32.const 3))) (i64.xor (i64.load (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3)))) (i64.extend_i32_u (local.get $imm))))
            (br $done_op)
          ) ;; op 0xbd: W_ACC_MIX
            (local.set $acc64 (i64.xor (local.get $acc64) (i64.load (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3))))))
            (br $done_op)
          ) ;; op 0xbe: W_MEM_LOAD
            (i64.store (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rd) (i32.const 7)) (i32.const 3))) (i64.load (i32.add (i32.const 0x18000) (i32.and (i32.and (local.get $v1) (i32.const 0xfff8)) (i32.const 0xfffc)))))
            (br $done_op)
          ) ;; op 0xbf: W_MEM_STORE
            (i64.store (i32.add (i32.const 0x18000) (i32.and (i32.and (local.get $v1) (i32.const 0xfff8)) (i32.const 0xfffc))) (i64.load (i32.add (i32.const 0x10040) (i32.shl (i32.and (local.get $rs2) (i32.const 7)) (i32.const 3)))))
            (br $done_op)
          ) ;; op 0xc0: F_FROM_I32
            (f64.store (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rd) (i32.const 7)) (i32.const 3))) (f64.mul (f64.convert_i32_s (i32.shr_s (i32.shl (local.get $v1) (i32.const 16)) (i32.const 16))) (f64.const 0.015625)))
            (br $done_op)
          ) ;; op 0xc1: F_TO_I32
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.trunc_f64_s (f64.max (f64.const -1000000.0) (f64.min (f64.const 1000000.0) (f64.load (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3))))))))
            (br $done_op)
          ) ;; op 0xc2: F_ADD
            (f64.store (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rd) (i32.const 7)) (i32.const 3))) (f64.max (f64.const -1000000.0) (f64.min (f64.const 1000000.0) (f64.add (f64.load (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3)))) (f64.load (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rs2) (i32.const 7)) (i32.const 3))))))))
            (br $done_op)
          ) ;; op 0xc3: F_SUB
            (f64.store (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rd) (i32.const 7)) (i32.const 3))) (f64.max (f64.const -1000000.0) (f64.min (f64.const 1000000.0) (f64.sub (f64.load (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3)))) (f64.load (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rs2) (i32.const 7)) (i32.const 3))))))))
            (br $done_op)
          ) ;; op 0xc4: F_MUL
            (f64.store (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rd) (i32.const 7)) (i32.const 3))) (f64.max (f64.const -1000000.0) (f64.min (f64.const 1000000.0) (f64.mul (f64.load (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3)))) (f64.mul (f64.load (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rs2) (i32.const 7)) (i32.const 3)))) (f64.const 0.001))))))
            (br $done_op)
          ) ;; op 0xc5: F_DIV_SAFE
            (f64.store (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rd) (i32.const 7)) (i32.const 3))) (f64.max (f64.const -1000000.0) (f64.min (f64.const 1000000.0) (f64.div (f64.load (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3)))) (f64.add (f64.abs (f64.load (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rs2) (i32.const 7)) (i32.const 3))))) (f64.const 1.0))))))
            (br $done_op)
          ) ;; op 0xc6: F_SQRT_ABS
            (f64.store (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rd) (i32.const 7)) (i32.const 3))) (f64.sqrt (f64.add (f64.abs (f64.load (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3))))) (f64.const 0.25))))
            (br $done_op)
          ) ;; op 0xc7: F_ABS
            (f64.store (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rd) (i32.const 7)) (i32.const 3))) (f64.abs (f64.load (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3))))))
            (br $done_op)
          ) ;; op 0xc8: F_NEG
            (f64.store (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rd) (i32.const 7)) (i32.const 3))) (f64.neg (f64.load (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3))))))
            (br $done_op)
          ) ;; op 0xc9: F_MIN
            (f64.store (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rd) (i32.const 7)) (i32.const 3))) (f64.min (f64.load (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3)))) (f64.load (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rs2) (i32.const 7)) (i32.const 3))))))
            (br $done_op)
          ) ;; op 0xca: F_MAX
            (f64.store (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rd) (i32.const 7)) (i32.const 3))) (f64.max (f64.load (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3)))) (f64.load (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rs2) (i32.const 7)) (i32.const 3))))))
            (br $done_op)
          ) ;; op 0xcb: F_FLOOR
            (f64.store (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rd) (i32.const 7)) (i32.const 3))) (f64.floor (f64.load (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3))))))
            (br $done_op)
          ) ;; op 0xcc: F_CEIL
            (f64.store (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rd) (i32.const 7)) (i32.const 3))) (f64.ceil (f64.load (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3))))))
            (br $done_op)
          ) ;; op 0xcd: F_TRUNC
            (f64.store (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rd) (i32.const 7)) (i32.const 3))) (f64.trunc (f64.load (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3))))))
            (br $done_op)
          ) ;; op 0xce: F_NEAREST
            (f64.store (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rd) (i32.const 7)) (i32.const 3))) (f64.nearest (f64.load (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3))))))
            (br $done_op)
          ) ;; op 0xcf: F_COPYSIGN
            (f64.store (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rd) (i32.const 7)) (i32.const 3))) (f64.copysign (f64.load (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3)))) (f64.load (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rs2) (i32.const 7)) (i32.const 3))))))
            (br $done_op)
          ) ;; op 0xd0: F_LERP
            (f64.store (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rd) (i32.const 7)) (i32.const 3))) (f64.max (f64.const -1000000.0) (f64.min (f64.const 1000000.0) (f64.add (f64.mul (f64.load (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3)))) (f64.const 0.75)) (f64.mul (f64.load (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rs2) (i32.const 7)) (i32.const 3)))) (f64.const 0.25))))))
            (br $done_op)
          ) ;; op 0xd1: F_FMA_EMU
            (f64.store (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rd) (i32.const 7)) (i32.const 3))) (f64.max (f64.const -1000000.0) (f64.min (f64.const 1000000.0) (f64.add (f64.load (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rd) (i32.const 7)) (i32.const 3)))) (f64.mul (f64.mul (f64.load (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3)))) (f64.load (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rs2) (i32.const 7)) (i32.const 3))))) (f64.const 0.0001))))))
            (br $done_op)
          ) ;; op 0xd2: F_DOT2
            (f64.store (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rd) (i32.const 7)) (i32.const 3))) (f64.max (f64.const -1000000.0) (f64.min (f64.const 1000000.0) (f64.add (f64.mul (f64.load (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3)))) (f64.const 0.5)) (f64.mul (f64.load (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rs2) (i32.const 7)) (i32.const 3)))) (f64.const 0.25))))))
            (br $done_op)
          ) ;; op 0xd3: F_NORM_STEP
            (f64.store (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rd) (i32.const 7)) (i32.const 3))) (f64.div (f64.load (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3)))) (f64.sqrt (f64.add (f64.mul (f64.load (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3)))) (f64.load (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3))))) (f64.const 1.0)))))
            (br $done_op)
          ) ;; op 0xd4: F_POLY2
            (local.set $f1 (f64.mul (f64.load (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3)))) (f64.const 0.001)))
            (f64.store (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rd) (i32.const 7)) (i32.const 3))) (f64.max (f64.const -1000000.0) (f64.min (f64.const 1000000.0) (f64.add (f64.mul (local.get $f1) (f64.add (local.get $f1) (f64.const 1.5))) (f64.const 0.5)))))
            (br $done_op)
          ) ;; op 0xd5: F_DAMP
            (f64.store (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rd) (i32.const 7)) (i32.const 3))) (f64.mul (f64.add (f64.load (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3)))) (f64.load (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rs2) (i32.const 7)) (i32.const 3))))) (f64.const 0.4375)))
            (br $done_op)
          ) ;; op 0xd6: F_CLAMP01
            (f64.store (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rd) (i32.const 7)) (i32.const 3))) (f64.max (f64.const 0.0) (f64.min (f64.const 1.0) (f64.load (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3)))))))
            (br $done_op)
          ) ;; op 0xd7: F_CMP_LT
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (f64.lt (f64.load (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3)))) (f64.load (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rs2) (i32.const 7)) (i32.const 3))))))
            (br $done_op)
          ) ;; op 0xd8: F_CMP_GE
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (f64.ge (f64.load (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3)))) (f64.load (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rs2) (i32.const 7)) (i32.const 3))))))
            (br $done_op)
          ) ;; op 0xd9: F_MEM_LOAD
            (f64.store (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rd) (i32.const 7)) (i32.const 3))) (f64.mul (f64.convert_i32_s (i32.load16_s (i32.add (i32.const 0x18000) (i32.and (local.get $v1) (i32.const 0xfffe))))) (f64.const 0.0625)))
            (br $done_op)
          ) ;; op 0xda: F_MEM_STORE
            (i32.store (i32.add (i32.const 0x18000) (i32.and (local.get $v1) (i32.const 0xfffc))) (i32.trunc_f64_s (f64.max (f64.const -1000000.0) (f64.min (f64.const 1000000.0) (f64.load (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3))))))))
            (br $done_op)
          ) ;; op 0xdb: F_HASH_BITS
            (local.set $acc64 (i64.mul (i64.xor (local.get $acc64) (i64.reinterpret_f64 (f64.load (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3)))))) (i64.const 0x100000001b3)))
            (br $done_op)
          ) ;; op 0xdc: F_RECIP_SAFE
            (f64.store (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rd) (i32.const 7)) (i32.const 3))) (f64.div (f64.const 1.0) (f64.add (f64.abs (f64.load (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3))))) (f64.const 1.0))))
            (br $done_op)
          ) ;; op 0xdd: F_AVG
            (f64.store (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rd) (i32.const 7)) (i32.const 3))) (f64.mul (f64.add (f64.load (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3)))) (f64.load (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rs2) (i32.const 7)) (i32.const 3))))) (f64.const 0.5)))
            (br $done_op)
          ) ;; op 0xde: F_DIFF_ABS
            (f64.store (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rd) (i32.const 7)) (i32.const 3))) (f64.abs (f64.sub (f64.load (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3)))) (f64.load (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rs2) (i32.const 7)) (i32.const 3)))))))
            (br $done_op)
          ) ;; op 0xdf: F_QUAD_MIX
            (f64.store (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rd) (i32.const 7)) (i32.const 3))) (f64.max (f64.const -1000000.0) (f64.min (f64.const 1000000.0) (f64.sub (f64.mul (f64.load (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rs1) (i32.const 7)) (i32.const 3)))) (f64.const 0.5)) (f64.mul (f64.load (i32.add (i32.const 0x10080) (i32.shl (i32.and (local.get $rs2) (i32.const 7)) (i32.const 3)))) (f64.const 0.25))))))
            (br $done_op)
          ) ;; op 0xe0: DFA_RESET
            (local.set $dfa_state (i32.const 0)) (local.set $dfa_acc (i32.const 0x811c9dc5))
            (br $done_op)
          ) ;; op 0xe1: DFA_STEP_CLASS
            (local.set $dfa_state (i32.and (i32.add (i32.mul (local.get $dfa_state) (i32.const 5)) (i32.and (local.get $v1) (i32.const 7))) (i32.const 63)))
            (br $done_op)
          ) ;; op 0xe2: DFA_PUSH_STATE
            (i32.store (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2))) (local.get $dfa_state))
            (local.set $sp (i32.and (i32.add (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (br $done_op)
          ) ;; op 0xe3: DFA_POP_STATE
            (local.set $sp (i32.and (i32.sub (local.get $sp) (i32.const 1)) (i32.const 4095)))
            (local.set $tmp (i32.load (i32.add (i32.const 0x11000) (i32.shl (i32.and (local.get $sp) (i32.const 4095)) (i32.const 2)))))
            (local.set $dfa_state (i32.and (local.get $tmp) (i32.const 63)))
            (br $done_op)
          ) ;; op 0xe4: DFA_TRANS_LUT
            (local.set $dfa_state (i32.and (i32.load8_u (i32.add (i32.const 0x18000) (i32.and (i32.xor (i32.shl (local.get $dfa_state) (i32.const 2)) (i32.and (local.get $v1) (i32.const 255))) (i32.const 0xffff)))) (i32.const 63)))
            (br $done_op)
          ) ;; op 0xe5: DFA_EMIT_TOK
            (local.set $dfa_acc (i32.mul (i32.xor (local.get $dfa_acc) (i32.or (local.get $dfa_state) (i32.shl (local.get $v1) (i32.const 6)))) (i32.const 16777619)))
            (br $done_op)
          ) ;; op 0xe6: DFA_VARINT_STEP
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.or (i32.shl (local.get $v1) (i32.const 7)) (i32.and (local.get $v2) (i32.const 0x7f))))
            (br $done_op)
          ) ;; op 0xe7: DFA_UTF8_CLASS
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (select (i32.const 0) (select (i32.const 1) (select (i32.const 2) (i32.const 3) (i32.lt_u (i32.and (local.get $v1) (i32.const 0xff)) (i32.const 0xe0))) (i32.lt_u (i32.and (local.get $v1) (i32.const 0xff)) (i32.const 0xc0))) (i32.lt_u (i32.and (local.get $v1) (i32.const 0xff)) (i32.const 0x80))))
            (br $done_op)
          ) ;; op 0xe8: DFA_TLV_HDR
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.or (i32.and (local.get $v1) (i32.const 0xff)) (i32.shl (i32.and (local.get $v2) (i32.const 0xfff)) (i32.const 8))))
            (br $done_op)
          ) ;; op 0xe9: DFA_RLE_STEP
            (local.set $dfa_acc (i32.add (local.get $dfa_acc) (i32.mul (i32.and (local.get $v1) (i32.const 0xff)) (i32.add (i32.and (local.get $imm) (i32.const 15)) (i32.const 1)))))
            (br $done_op)
          ) ;; op 0xea: DFA_CRC_BYTE
            (local.set $dfa_acc (i32.xor (i32.shr_u (local.get $dfa_acc) (i32.const 8)) (i32.mul (i32.and (i32.xor (local.get $dfa_acc) (local.get $v1)) (i32.const 0xff)) (i32.const 0x04c11db7))))
            (br $done_op)
          ) ;; op 0xeb: DFA_MATCH_DELIM
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.or (i32.eq (i32.and (local.get $v1) (i32.const 0x7f)) (i32.const 0x3b)) (i32.eq (i32.and (local.get $v1) (i32.const 0x7f)) (i32.const 0x0a))))
            (br $done_op)
          ) ;; op 0xec: DFA_ESCAPE_TOG
            (local.set $dfa_state (i32.xor (local.get $dfa_state) (i32.const 1)))
            (br $done_op)
          ) ;; op 0xed: DFA_DEPTH_INC
            (local.set $dfa_state (i32.and (i32.add (local.get $dfa_state) (i32.const 1)) (i32.const 63)))
            (br $done_op)
          ) ;; op 0xee: DFA_DEPTH_DEC
            (local.set $dfa_state (i32.and (i32.sub (local.get $dfa_state) (i32.const 1)) (i32.const 63)))
            (br $done_op)
          ) ;; op 0xef: DFA_ACC_HASH
            (local.set $acc64 (i64.mul (i64.xor (local.get $acc64) (i64.extend_i32_u (local.get $dfa_acc))) (i64.const 0x100000001b3)))
            (br $done_op)
          ) ;; op 0xf0: DFA_ACCEPT_CHK
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.and (i32.eq (i32.and (local.get $dfa_state) (i32.const 3)) (i32.const 0)) (i32.ne (local.get $dfa_acc) (i32.const 0))))
            (br $done_op)
          ) ;; op 0xf1: DFA_REJECT_REC
            (if (i32.gt_u (local.get $dfa_state) (i32.const 48)) (then (local.set $dfa_state (i32.and (local.get $dfa_state) (i32.const 7)))))
            (br $done_op)
          ) ;; op 0xf2: DFA_SLIDE_WIN
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.or (i32.shl (local.get $v1) (i32.const 8)) (i32.and (local.get $v2) (i32.const 0xff))))
            (br $done_op)
          ) ;; op 0xf3: DFA_NIBBLE_PK
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.or (i32.shl (i32.and (local.get $v1) (i32.const 15)) (i32.const 4)) (i32.and (local.get $v2) (i32.const 15))))
            (br $done_op)
          ) ;; op 0xf4: DFA_BITPK_PUSH
            (local.set $dfa_acc (i32.or (i32.shl (local.get $dfa_acc) (i32.const 4)) (i32.and (local.get $v1) (i32.const 15))))
            (br $done_op)
          ) ;; op 0xf5: DFA_BITPK_POP
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.and (local.get $dfa_acc) (i32.const 0xff)))
            (local.set $dfa_acc (i32.shr_u (local.get $dfa_acc) (i32.const 4)))
            (br $done_op)
          ) ;; op 0xf6: DFA_CKSUM_FIN
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.xor (local.get $dfa_acc) (i32.shr_u (local.get $dfa_acc) (i32.const 16))))
            (br $done_op)
          ) ;; op 0xf7: DFA_STATE_MIX
            (local.set $dfa_state (i32.and (i32.xor (local.get $dfa_state) (i32.shr_u (local.get $dfa_acc) (i32.const 11))) (i32.const 63)))
            (br $done_op)
          ) ;; op 0xf8: DFA_TABLE_JMP4
            (block $dj_done
              (block $dj3 (block $dj2 (block $dj1 (block $dj0
                (br_table $dj0 $dj1 $dj2 $dj3 (i32.and (local.get $dfa_state) (i32.const 3)))
              )
                (local.set $dfa_acc (i32.add (local.get $dfa_acc) (local.get $v1))) (br $dj_done))
                (local.set $dfa_acc (i32.xor (local.get $dfa_acc) (local.get $v2))) (br $dj_done))
                (local.set $dfa_acc (i32.rotl (local.get $dfa_acc) (i32.const 5))) (br $dj_done))
                (local.set $dfa_acc (i32.sub (local.get $dfa_acc) (local.get $imm)))
            )
            (br $done_op)
          ) ;; op 0xf9: DFA_TOK_COUNT
            (i32.store (i32.const 0x16000) (i32.add (i32.load (i32.const 0x16000)) (i32.const 1)))
            (br $done_op)
          ) ;; op 0xfa: DFA_SYNC_MARK
            (local.set $dfa_acc (i32.xor (local.get $dfa_acc) (i32.const 0x1a2b3c4d)))
            (br $done_op)
          ) ;; op 0xfb: DFA_FRAME_END
            (i32.store (i32.add (i32.const 0x18000) (i32.and (i32.shl (local.get $dfa_state) (i32.const 2)) (i32.const 0xfffc))) (local.get $dfa_acc))
            (br $done_op)
          ) ;; op 0xfc: DFA_ERR_COUNT
            (i32.store (i32.const 0x16004) (i32.add (i32.load (i32.const 0x16004)) (i32.and (local.get $dfa_state) (i32.const 1))))
            (br $done_op)
          ) ;; op 0xfd: DFA_FLUSH_BUF
            (i32.store (i32.add (i32.const 0x10000) (i32.shl (local.get $rd) (i32.const 2))) (i32.xor (local.get $dfa_acc) (local.get $dfa_state)))
            (br $done_op)
          ) ;; op 0xfe: VM_CHECKPOINT
            (local.set $acc64 (i64.rotl (i64.xor (local.get $acc64) (i64.extend_i32_u (i32.xor (local.get $dfa_acc) (local.get $v1)))) (i64.const 7)))
            (br $done_op)
          ) ;; op 0xff: VM_HALT
            (br $halt)
        ) ;; end $done_op
        (br $dispatch)
      ) ;; end $dispatch
    ) ;; end $halt

    ;; Fold final VM state (registers, wide regs, f64 regs, histogram, stack top, DFA state)
    (local.set $acc64 (i64.mul (i64.xor (local.get $acc64) (i64.extend_i32_u (local.get $steps))) (i64.const 0x100000001b3)))
    (local.set $acc64 (i64.mul (i64.xor (local.get $acc64) (i64.extend_i32_u (local.get $dfa_acc))) (i64.const 0x100000001b3)))
    (local.set $acc64 (i64.mul (i64.xor (local.get $acc64) (i64.extend_i32_u (local.get $sp))) (i64.const 0x100000001b3)))

    (local.set $tmp (i32.const 0))
    (loop $hash_r
      (local.set $acc64
        (i64.mul
          (i64.xor (local.get $acc64) (i64.extend_i32_u (i32.load (i32.add (i32.const 0x10000) (i32.shl (local.get $tmp) (i32.const 2))))))
          (i64.const 0x100000001b3)))
      (local.set $tmp (i32.add (local.get $tmp) (i32.const 1)))
      (br_if $hash_r (i32.lt_u (local.get $tmp) (i32.const 16)))
    )

    (local.set $tmp (i32.const 0))
    (loop $hash_wf
      (local.set $acc64
        (i64.mul
          (i64.xor (local.get $acc64) (i64.load (i32.add (i32.const 0x10040) (i32.shl (local.get $tmp) (i32.const 3)))))
          (i64.const 0x100000001b3)))
      (local.set $acc64
        (i64.mul
          (i64.xor (local.get $acc64) (i64.reinterpret_f64 (f64.load (i32.add (i32.const 0x10080) (i32.shl (local.get $tmp) (i32.const 3))))))
          (i64.const 0x100000001b3)))
      (local.set $tmp (i32.add (local.get $tmp) (i32.const 1)))
      (br_if $hash_wf (i32.lt_u (local.get $tmp) (i32.const 8)))
    )

    ;; Hash all 257 opcode histogram counters
    (local.set $tmp (i32.const 0))
    (loop $hash_hist
      (local.set $acc64
        (i64.mul
          (i64.xor (local.get $acc64) (i64.extend_i32_u (i32.load (i32.add (i32.const 0x10100) (i32.shl (local.get $tmp) (i32.const 2))))))
          (i64.const 0x100000001b3)))
      (local.set $tmp (i32.add (local.get $tmp) (i32.const 1)))
      (br_if $hash_hist (i32.lt_u (local.get $tmp) (i32.const 257)))
    )

    (local.get $acc64)
  )

  ;; Engine 2: 64-way nested br_table protocol DFA lexer (8 states x 8 byte classes)
  (func $run_protocol_dfa (param $len i32) (result i64)
    (local $i i32)
    (local $b i32)
    (local $cls i32)
    (local $state i32)
    (local $key i32)
    (local $tok_hash i64)
    (local $tokens i32)
    (local $errs i32)
    (local $depth i32)
    (local.set $state (i32.const 0))
    (local.set $tok_hash (i64.const 0xcbf29ce484222325))
    (local.set $i (i32.const 0))
    (loop $scan
      (local.set $b (i32.load8_u (i32.add (i32.const 0x28000) (local.get $i))))
      ;; Classify byte into 0..8 (class 8 intentionally triggers default fallback!)
      (local.set $cls (i32.rem_u (local.get $b) (i32.const 9)))
      (local.set $key (i32.add (i32.shl (local.get $state) (i32.const 3)) (local.get $cls)))
      (block $dfa_next
        (block $d63
        (block $d62
        (block $d61
        (block $d60
        (block $d59
        (block $d58
        (block $d57
        (block $d56
        (block $d55
        (block $d54
        (block $d53
        (block $d52
        (block $d51
        (block $d50
        (block $d49
        (block $d48
        (block $d47
        (block $d46
        (block $d45
        (block $d44
        (block $d43
        (block $d42
        (block $d41
        (block $d40
        (block $d39
        (block $d38
        (block $d37
        (block $d36
        (block $d35
        (block $d34
        (block $d33
        (block $d32
        (block $d31
        (block $d30
        (block $d29
        (block $d28
        (block $d27
        (block $d26
        (block $d25
        (block $d24
        (block $d23
        (block $d22
        (block $d21
        (block $d20
        (block $d19
        (block $d18
        (block $d17
        (block $d16
        (block $d15
        (block $d14
        (block $d13
        (block $d12
        (block $d11
        (block $d10
        (block $d9
        (block $d8
        (block $d7
        (block $d6
        (block $d5
        (block $d4
        (block $d3
        (block $d2
        (block $d1
        (block $d0
        (block $d_def
          (br_table $d0 $d1 $d2 $d3 $d4 $d5 $d6 $d7 $d8 $d9 $d10 $d11 $d12 $d13 $d14 $d15 $d16 $d17 $d18 $d19 $d20 $d21 $d22 $d23 $d24 $d25 $d26 $d27 $d28 $d29 $d30 $d31 $d32 $d33 $d34 $d35 $d36 $d37 $d38 $d39 $d40 $d41 $d42 $d43 $d44 $d45 $d46 $d47 $d48 $d49 $d50 $d51 $d52 $d53 $d54 $d55 $d56 $d57 $d58 $d59 $d60 $d61 $d62 $d63 $d_def (local.get $key))
        )
        ;; Default fallback: invalid/sentinel byte -> error recovery
        (local.set $errs (i32.add (local.get $errs) (i32.const 1)))
        (local.set $state (i32.and (i32.xor (local.get $state) (local.get $b)) (i32.const 7)))
        (local.set $tok_hash (i64.mul (i64.xor (local.get $tok_hash) (i64.extend_i32_u (i32.or (local.get $b) (i32.const 0x100)))) (i64.const 0x100000001b3)))
        (br $dfa_next)
        ) ;; d0 (state=0, class=0)
        (local.set $tokens (i32.add (local.get $tokens) (i32.const 1)))
        (local.set $state (i32.const 1))
        (local.set $tok_hash (i64.mul (i64.xor (local.get $tok_hash) (i64.extend_i32_u (i32.add (local.get $b) (i32.const 1)))) (i64.const 0x100000001b3)))
        (br $dfa_next)
        ) ;; d1 (state=0, class=1)
        (local.set $depth (i32.and (i32.add (local.get $depth) (i32.const 1)) (i32.const 31)))
        (local.set $state (i32.const 2))
        (local.set $tok_hash (i64.rotl (i64.xor (local.get $tok_hash) (i64.extend_i32_u (local.get $depth))) (i64.const 2)))
        (br $dfa_next)
        ) ;; d2 (state=0, class=2)
        (local.set $depth (i32.and (i32.sub (local.get $depth) (i32.const 1)) (i32.const 31)))
        (local.set $state (i32.const 5))
        (local.set $tok_hash (i64.add (local.get $tok_hash) (i64.extend_i32_u (i32.xor (local.get $b) (i32.const 14)))))
        (br $dfa_next)
        ) ;; d3 (state=0, class=3)
        (local.set $state (select (i32.const 4) (i32.const 4) (i32.and (local.get $b) (i32.const 1))))
        (local.set $tok_hash (i64.mul (i64.xor (local.get $tok_hash) (i64.extend_i32_u (local.get $b))) (i64.const 0x100000001b3)))
        (br $dfa_next)
        ) ;; d4 (state=0, class=4)
        (local.set $state (i32.const 3))
        (local.set $tokens (i32.add (local.get $tokens) (i32.and (local.get $depth) (i32.const 1))))
        (local.set $tok_hash (i64.xor (local.get $tok_hash) (i64.shl (i64.extend_i32_u (local.get $b)) (i64.const 0))))
        (br $dfa_next)
        ) ;; d5 (state=0, class=5)
        (local.set $state (i32.const 5))
        (local.set $tok_hash (i64.rotr (i64.add (local.get $tok_hash) (i64.extend_i32_u (local.get $b))) (i64.const 3)))
        (br $dfa_next)
        ) ;; d6 (state=0, class=6)
        (local.set $state (i32.const 5))
        (local.set $errs (i32.add (local.get $errs) (i32.eqz (local.get $depth))))
        (local.set $tok_hash (i64.mul (i64.xor (local.get $tok_hash) (i64.extend_i32_u (i32.add (local.get $tokens) (local.get $b)))) (i64.const 0x100000001b3)))
        (br $dfa_next)
        ) ;; d7 (state=0, class=7)
        (local.set $state (i32.const 7))
        (local.set $tok_hash (i64.xor (local.get $tok_hash) (i64.extend_i32_u (i32.mul (local.get $b) (i32.const 10)))))
        (br $dfa_next)
        ) ;; d8 (state=1, class=0)
        (local.set $tokens (i32.add (local.get $tokens) (i32.const 1)))
        (local.set $state (i32.const 4))
        (local.set $tok_hash (i64.mul (i64.xor (local.get $tok_hash) (i64.extend_i32_u (i32.add (local.get $b) (i32.const 9)))) (i64.const 0x100000001b3)))
        (br $dfa_next)
        ) ;; d9 (state=1, class=1)
        (local.set $depth (i32.and (i32.add (local.get $depth) (i32.const 1)) (i32.const 31)))
        (local.set $state (i32.const 3))
        (local.set $tok_hash (i64.rotl (i64.xor (local.get $tok_hash) (i64.extend_i32_u (local.get $depth))) (i64.const 10)))
        (br $dfa_next)
        ) ;; d10 (state=1, class=2)
        (local.set $depth (i32.and (i32.sub (local.get $depth) (i32.const 1)) (i32.const 31)))
        (local.set $state (i32.const 4))
        (local.set $tok_hash (i64.add (local.get $tok_hash) (i64.extend_i32_u (i32.xor (local.get $b) (i32.const 70)))))
        (br $dfa_next)
        ) ;; d11 (state=1, class=3)
        (local.set $state (select (i32.const 7) (i32.const 5) (i32.and (local.get $b) (i32.const 1))))
        (local.set $tok_hash (i64.mul (i64.xor (local.get $tok_hash) (i64.extend_i32_u (local.get $b))) (i64.const 0x100000001b3)))
        (br $dfa_next)
        ) ;; d12 (state=1, class=4)
        (local.set $state (i32.const 4))
        (local.set $tokens (i32.add (local.get $tokens) (i32.and (local.get $depth) (i32.const 1))))
        (local.set $tok_hash (i64.xor (local.get $tok_hash) (i64.shl (i64.extend_i32_u (local.get $b)) (i64.const 4))))
        (br $dfa_next)
        ) ;; d13 (state=1, class=5)
        (local.set $state (i32.const 4))
        (local.set $tok_hash (i64.rotr (i64.add (local.get $tok_hash) (i64.extend_i32_u (local.get $b))) (i64.const 4)))
        (br $dfa_next)
        ) ;; d14 (state=1, class=6)
        (local.set $state (i32.const 0))
        (local.set $errs (i32.add (local.get $errs) (i32.eqz (local.get $depth))))
        (local.set $tok_hash (i64.mul (i64.xor (local.get $tok_hash) (i64.extend_i32_u (i32.add (local.get $tokens) (local.get $b)))) (i64.const 0x100000001b3)))
        (br $dfa_next)
        ) ;; d15 (state=1, class=7)
        (local.set $state (i32.const 6))
        (local.set $tok_hash (i64.xor (local.get $tok_hash) (i64.extend_i32_u (i32.mul (local.get $b) (i32.const 18)))))
        (br $dfa_next)
        ) ;; d16 (state=2, class=0)
        (local.set $tokens (i32.add (local.get $tokens) (i32.const 1)))
        (local.set $state (i32.const 7))
        (local.set $tok_hash (i64.mul (i64.xor (local.get $tok_hash) (i64.extend_i32_u (i32.add (local.get $b) (i32.const 17)))) (i64.const 0x100000001b3)))
        (br $dfa_next)
        ) ;; d17 (state=2, class=1)
        (local.set $depth (i32.and (i32.add (local.get $depth) (i32.const 1)) (i32.const 31)))
        (local.set $state (i32.const 4))
        (local.set $tok_hash (i64.rotl (i64.xor (local.get $tok_hash) (i64.extend_i32_u (local.get $depth))) (i64.const 5)))
        (br $dfa_next)
        ) ;; d18 (state=2, class=2)
        (local.set $depth (i32.and (i32.sub (local.get $depth) (i32.const 1)) (i32.const 31)))
        (local.set $state (i32.const 7))
        (local.set $tok_hash (i64.add (local.get $tok_hash) (i64.extend_i32_u (i32.xor (local.get $b) (i32.const 126)))))
        (br $dfa_next)
        ) ;; d19 (state=2, class=3)
        (local.set $state (select (i32.const 2) (i32.const 6) (i32.and (local.get $b) (i32.const 1))))
        (local.set $tok_hash (i64.mul (i64.xor (local.get $tok_hash) (i64.extend_i32_u (local.get $b))) (i64.const 0x100000001b3)))
        (br $dfa_next)
        ) ;; d20 (state=2, class=4)
        (local.set $state (i32.const 5))
        (local.set $tokens (i32.add (local.get $tokens) (i32.and (local.get $depth) (i32.const 1))))
        (local.set $tok_hash (i64.xor (local.get $tok_hash) (i64.shl (i64.extend_i32_u (local.get $b)) (i64.const 8))))
        (br $dfa_next)
        ) ;; d21 (state=2, class=5)
        (local.set $state (i32.const 7))
        (local.set $tok_hash (i64.rotr (i64.add (local.get $tok_hash) (i64.extend_i32_u (local.get $b))) (i64.const 5)))
        (br $dfa_next)
        ) ;; d22 (state=2, class=6)
        (local.set $state (i32.const 7))
        (local.set $errs (i32.add (local.get $errs) (i32.eqz (local.get $depth))))
        (local.set $tok_hash (i64.mul (i64.xor (local.get $tok_hash) (i64.extend_i32_u (i32.add (local.get $tokens) (local.get $b)))) (i64.const 0x100000001b3)))
        (br $dfa_next)
        ) ;; d23 (state=2, class=7)
        (local.set $state (i32.const 5))
        (local.set $tok_hash (i64.xor (local.get $tok_hash) (i64.extend_i32_u (i32.mul (local.get $b) (i32.const 26)))))
        (br $dfa_next)
        ) ;; d24 (state=3, class=0)
        (local.set $tokens (i32.add (local.get $tokens) (i32.const 1)))
        (local.set $state (i32.const 2))
        (local.set $tok_hash (i64.mul (i64.xor (local.get $tok_hash) (i64.extend_i32_u (i32.add (local.get $b) (i32.const 25)))) (i64.const 0x100000001b3)))
        (br $dfa_next)
        ) ;; d25 (state=3, class=1)
        (local.set $depth (i32.and (i32.add (local.get $depth) (i32.const 1)) (i32.const 31)))
        (local.set $state (i32.const 5))
        (local.set $tok_hash (i64.rotl (i64.xor (local.get $tok_hash) (i64.extend_i32_u (local.get $depth))) (i64.const 13)))
        (br $dfa_next)
        ) ;; d26 (state=3, class=2)
        (local.set $depth (i32.and (i32.sub (local.get $depth) (i32.const 1)) (i32.const 31)))
        (local.set $state (i32.const 6))
        (local.set $tok_hash (i64.add (local.get $tok_hash) (i64.extend_i32_u (i32.xor (local.get $b) (i32.const 182)))))
        (br $dfa_next)
        ) ;; d27 (state=3, class=3)
        (local.set $state (select (i32.const 5) (i32.const 7) (i32.and (local.get $b) (i32.const 1))))
        (local.set $tok_hash (i64.mul (i64.xor (local.get $tok_hash) (i64.extend_i32_u (local.get $b))) (i64.const 0x100000001b3)))
        (br $dfa_next)
        ) ;; d28 (state=3, class=4)
        (local.set $state (i32.const 6))
        (local.set $tokens (i32.add (local.get $tokens) (i32.and (local.get $depth) (i32.const 1))))
        (local.set $tok_hash (i64.xor (local.get $tok_hash) (i64.shl (i64.extend_i32_u (local.get $b)) (i64.const 12))))
        (br $dfa_next)
        ) ;; d29 (state=3, class=5)
        (local.set $state (i32.const 6))
        (local.set $tok_hash (i64.rotr (i64.add (local.get $tok_hash) (i64.extend_i32_u (local.get $b))) (i64.const 6)))
        (br $dfa_next)
        ) ;; d30 (state=3, class=6)
        (local.set $state (i32.const 2))
        (local.set $errs (i32.add (local.get $errs) (i32.eqz (local.get $depth))))
        (local.set $tok_hash (i64.mul (i64.xor (local.get $tok_hash) (i64.extend_i32_u (i32.add (local.get $tokens) (local.get $b)))) (i64.const 0x100000001b3)))
        (br $dfa_next)
        ) ;; d31 (state=3, class=7)
        (local.set $state (i32.const 4))
        (local.set $tok_hash (i64.xor (local.get $tok_hash) (i64.extend_i32_u (i32.mul (local.get $b) (i32.const 34)))))
        (br $dfa_next)
        ) ;; d32 (state=4, class=0)
        (local.set $tokens (i32.add (local.get $tokens) (i32.const 1)))
        (local.set $state (i32.const 5))
        (local.set $tok_hash (i64.mul (i64.xor (local.get $tok_hash) (i64.extend_i32_u (i32.add (local.get $b) (i32.const 33)))) (i64.const 0x100000001b3)))
        (br $dfa_next)
        ) ;; d33 (state=4, class=1)
        (local.set $depth (i32.and (i32.add (local.get $depth) (i32.const 1)) (i32.const 31)))
        (local.set $state (i32.const 6))
        (local.set $tok_hash (i64.rotl (i64.xor (local.get $tok_hash) (i64.extend_i32_u (local.get $depth))) (i64.const 8)))
        (br $dfa_next)
        ) ;; d34 (state=4, class=2)
        (local.set $depth (i32.and (i32.sub (local.get $depth) (i32.const 1)) (i32.const 31)))
        (local.set $state (i32.const 1))
        (local.set $tok_hash (i64.add (local.get $tok_hash) (i64.extend_i32_u (i32.xor (local.get $b) (i32.const 238)))))
        (br $dfa_next)
        ) ;; d35 (state=4, class=3)
        (local.set $state (select (i32.const 0) (i32.const 0) (i32.and (local.get $b) (i32.const 1))))
        (local.set $tok_hash (i64.mul (i64.xor (local.get $tok_hash) (i64.extend_i32_u (local.get $b))) (i64.const 0x100000001b3)))
        (br $dfa_next)
        ) ;; d36 (state=4, class=4)
        (local.set $state (i32.const 7))
        (local.set $tokens (i32.add (local.get $tokens) (i32.and (local.get $depth) (i32.const 1))))
        (local.set $tok_hash (i64.xor (local.get $tok_hash) (i64.shl (i64.extend_i32_u (local.get $b)) (i64.const 16))))
        (br $dfa_next)
        ) ;; d37 (state=4, class=5)
        (local.set $state (i32.const 1))
        (local.set $tok_hash (i64.rotr (i64.add (local.get $tok_hash) (i64.extend_i32_u (local.get $b))) (i64.const 7)))
        (br $dfa_next)
        ) ;; d38 (state=4, class=6)
        (local.set $state (i32.const 1))
        (local.set $errs (i32.add (local.get $errs) (i32.eqz (local.get $depth))))
        (local.set $tok_hash (i64.mul (i64.xor (local.get $tok_hash) (i64.extend_i32_u (i32.add (local.get $tokens) (local.get $b)))) (i64.const 0x100000001b3)))
        (br $dfa_next)
        ) ;; d39 (state=4, class=7)
        (local.set $state (i32.const 3))
        (local.set $tok_hash (i64.xor (local.get $tok_hash) (i64.extend_i32_u (i32.mul (local.get $b) (i32.const 42)))))
        (br $dfa_next)
        ) ;; d40 (state=5, class=0)
        (local.set $tokens (i32.add (local.get $tokens) (i32.const 1)))
        (local.set $state (i32.const 0))
        (local.set $tok_hash (i64.mul (i64.xor (local.get $tok_hash) (i64.extend_i32_u (i32.add (local.get $b) (i32.const 41)))) (i64.const 0x100000001b3)))
        (br $dfa_next)
        ) ;; d41 (state=5, class=1)
        (local.set $depth (i32.and (i32.add (local.get $depth) (i32.const 1)) (i32.const 31)))
        (local.set $state (i32.const 7))
        (local.set $tok_hash (i64.rotl (i64.xor (local.get $tok_hash) (i64.extend_i32_u (local.get $depth))) (i64.const 3)))
        (br $dfa_next)
        ) ;; d42 (state=5, class=2)
        (local.set $depth (i32.and (i32.sub (local.get $depth) (i32.const 1)) (i32.const 31)))
        (local.set $state (i32.const 0))
        (local.set $tok_hash (i64.add (local.get $tok_hash) (i64.extend_i32_u (i32.xor (local.get $b) (i32.const 294)))))
        (br $dfa_next)
        ) ;; d43 (state=5, class=3)
        (local.set $state (select (i32.const 3) (i32.const 1) (i32.and (local.get $b) (i32.const 1))))
        (local.set $tok_hash (i64.mul (i64.xor (local.get $tok_hash) (i64.extend_i32_u (local.get $b))) (i64.const 0x100000001b3)))
        (br $dfa_next)
        ) ;; d44 (state=5, class=4)
        (local.set $state (i32.const 0))
        (local.set $tokens (i32.add (local.get $tokens) (i32.and (local.get $depth) (i32.const 1))))
        (local.set $tok_hash (i64.xor (local.get $tok_hash) (i64.shl (i64.extend_i32_u (local.get $b)) (i64.const 20))))
        (br $dfa_next)
        ) ;; d45 (state=5, class=5)
        (local.set $state (i32.const 0))
        (local.set $tok_hash (i64.rotr (i64.add (local.get $tok_hash) (i64.extend_i32_u (local.get $b))) (i64.const 8)))
        (br $dfa_next)
        ) ;; d46 (state=5, class=6)
        (local.set $state (i32.const 4))
        (local.set $errs (i32.add (local.get $errs) (i32.eqz (local.get $depth))))
        (local.set $tok_hash (i64.mul (i64.xor (local.get $tok_hash) (i64.extend_i32_u (i32.add (local.get $tokens) (local.get $b)))) (i64.const 0x100000001b3)))
        (br $dfa_next)
        ) ;; d47 (state=5, class=7)
        (local.set $state (i32.const 2))
        (local.set $tok_hash (i64.xor (local.get $tok_hash) (i64.extend_i32_u (i32.mul (local.get $b) (i32.const 50)))))
        (br $dfa_next)
        ) ;; d48 (state=6, class=0)
        (local.set $tokens (i32.add (local.get $tokens) (i32.const 1)))
        (local.set $state (i32.const 3))
        (local.set $tok_hash (i64.mul (i64.xor (local.get $tok_hash) (i64.extend_i32_u (i32.add (local.get $b) (i32.const 49)))) (i64.const 0x100000001b3)))
        (br $dfa_next)
        ) ;; d49 (state=6, class=1)
        (local.set $depth (i32.and (i32.add (local.get $depth) (i32.const 1)) (i32.const 31)))
        (local.set $state (i32.const 0))
        (local.set $tok_hash (i64.rotl (i64.xor (local.get $tok_hash) (i64.extend_i32_u (local.get $depth))) (i64.const 11)))
        (br $dfa_next)
        ) ;; d50 (state=6, class=2)
        (local.set $depth (i32.and (i32.sub (local.get $depth) (i32.const 1)) (i32.const 31)))
        (local.set $state (i32.const 3))
        (local.set $tok_hash (i64.add (local.get $tok_hash) (i64.extend_i32_u (i32.xor (local.get $b) (i32.const 350)))))
        (br $dfa_next)
        ) ;; d51 (state=6, class=3)
        (local.set $state (select (i32.const 6) (i32.const 2) (i32.and (local.get $b) (i32.const 1))))
        (local.set $tok_hash (i64.mul (i64.xor (local.get $tok_hash) (i64.extend_i32_u (local.get $b))) (i64.const 0x100000001b3)))
        (br $dfa_next)
        ) ;; d52 (state=6, class=4)
        (local.set $state (i32.const 1))
        (local.set $tokens (i32.add (local.get $tokens) (i32.and (local.get $depth) (i32.const 1))))
        (local.set $tok_hash (i64.xor (local.get $tok_hash) (i64.shl (i64.extend_i32_u (local.get $b)) (i64.const 24))))
        (br $dfa_next)
        ) ;; d53 (state=6, class=5)
        (local.set $state (i32.const 3))
        (local.set $tok_hash (i64.rotr (i64.add (local.get $tok_hash) (i64.extend_i32_u (local.get $b))) (i64.const 9)))
        (br $dfa_next)
        ) ;; d54 (state=6, class=6)
        (local.set $state (i32.const 3))
        (local.set $errs (i32.add (local.get $errs) (i32.eqz (local.get $depth))))
        (local.set $tok_hash (i64.mul (i64.xor (local.get $tok_hash) (i64.extend_i32_u (i32.add (local.get $tokens) (local.get $b)))) (i64.const 0x100000001b3)))
        (br $dfa_next)
        ) ;; d55 (state=6, class=7)
        (local.set $state (i32.const 1))
        (local.set $tok_hash (i64.xor (local.get $tok_hash) (i64.extend_i32_u (i32.mul (local.get $b) (i32.const 58)))))
        (br $dfa_next)
        ) ;; d56 (state=7, class=0)
        (local.set $tokens (i32.add (local.get $tokens) (i32.const 1)))
        (local.set $state (i32.const 6))
        (local.set $tok_hash (i64.mul (i64.xor (local.get $tok_hash) (i64.extend_i32_u (i32.add (local.get $b) (i32.const 57)))) (i64.const 0x100000001b3)))
        (br $dfa_next)
        ) ;; d57 (state=7, class=1)
        (local.set $depth (i32.and (i32.add (local.get $depth) (i32.const 1)) (i32.const 31)))
        (local.set $state (i32.const 1))
        (local.set $tok_hash (i64.rotl (i64.xor (local.get $tok_hash) (i64.extend_i32_u (local.get $depth))) (i64.const 6)))
        (br $dfa_next)
        ) ;; d58 (state=7, class=2)
        (local.set $depth (i32.and (i32.sub (local.get $depth) (i32.const 1)) (i32.const 31)))
        (local.set $state (i32.const 2))
        (local.set $tok_hash (i64.add (local.get $tok_hash) (i64.extend_i32_u (i32.xor (local.get $b) (i32.const 406)))))
        (br $dfa_next)
        ) ;; d59 (state=7, class=3)
        (local.set $state (select (i32.const 1) (i32.const 3) (i32.and (local.get $b) (i32.const 1))))
        (local.set $tok_hash (i64.mul (i64.xor (local.get $tok_hash) (i64.extend_i32_u (local.get $b))) (i64.const 0x100000001b3)))
        (br $dfa_next)
        ) ;; d60 (state=7, class=4)
        (local.set $state (i32.const 2))
        (local.set $tokens (i32.add (local.get $tokens) (i32.and (local.get $depth) (i32.const 1))))
        (local.set $tok_hash (i64.xor (local.get $tok_hash) (i64.shl (i64.extend_i32_u (local.get $b)) (i64.const 28))))
        (br $dfa_next)
        ) ;; d61 (state=7, class=5)
        (local.set $state (i32.const 2))
        (local.set $tok_hash (i64.rotr (i64.add (local.get $tok_hash) (i64.extend_i32_u (local.get $b))) (i64.const 10)))
        (br $dfa_next)
        ) ;; d62 (state=7, class=6)
        (local.set $state (i32.const 6))
        (local.set $errs (i32.add (local.get $errs) (i32.eqz (local.get $depth))))
        (local.set $tok_hash (i64.mul (i64.xor (local.get $tok_hash) (i64.extend_i32_u (i32.add (local.get $tokens) (local.get $b)))) (i64.const 0x100000001b3)))
        (br $dfa_next)
        ) ;; d63 (state=7, class=7)
        (local.set $state (i32.const 0))
        (local.set $tok_hash (i64.xor (local.get $tok_hash) (i64.extend_i32_u (i32.mul (local.get $b) (i32.const 66)))))
      ) ;; end $dfa_next
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $scan (i32.lt_u (local.get $i) (local.get $len)))
    )
    (i64.xor
      (local.get $tok_hash)
      (i64.or (i64.extend_i32_u (local.get $tokens)) (i64.shl (i64.extend_i32_u (local.get $errs)) (i64.const 32))))
  )

  ;; Populate 32 KiB protocol stream at 0x28000 for the 64-way DFA engine
  (func $init_protocol_stream (param $len i32) (param $seed i32)
    (local $i i32)
    (local $s i32)
    (local.set $s (local.get $seed))
    (local.set $i (i32.const 0))
    (loop $fill
      (local.set $s (call $next_rng (local.get $s)))
      (i32.store (i32.add (i32.const 0x28000) (local.get $i)) (local.get $s))
      (local.set $i (i32.add (local.get $i) (i32.const 4)))
      (br_if $fill (i32.lt_u (local.get $i) (local.get $len)))
    )
  )

  ;; Hash scratch RAM stride to verify memory-mutating opcodes
  (func $hash_scratch_ram (param $h i64) (result i64)
    (local $i i32)
    (local.set $i (i32.const 0))
    (loop $hr
      (local.set $h
        (i64.mul
          (i64.xor (local.get $h) (i64.extend_i32_u (i32.load (i32.add (i32.const 0x18000) (local.get $i)))))
          (i64.const 0x100000001b3)))
      (local.set $i (i32.add (local.get $i) (i32.const 64)))
      (br_if $hr (i32.lt_u (local.get $i) (i32.const 65536)))
    )
    (local.get $h)
  )

  (func (export "benchmark") (result i64)
    (local $digest i64)
    (local $mode i32)
    (local $rep i32)
    (local $seed i32)

    (local.set $digest (i64.const 0xcbf29ce484222325))
    (local.set $seed (i32.const 0x13579bdf))

    ;; Execute 4 distinct bytecode program profiles x 3 passes = 12 VM runs (~196,000 instructions)
    (local.set $mode (i32.const 0))
    (loop $modes
      (call $init_vm_state (i32.xor (local.get $seed) (i32.mul (local.get $mode) (i32.const 0x9e3779b9))))
      (call $synth_program (local.get $mode) (i32.const 16384) (i32.add (local.get $seed) (i32.mul (local.get $mode) (i32.const 0x243f6a88))))

      (local.set $rep (i32.const 0))
      (loop $reps
        (local.set $digest
          (i64.mul
            (i64.xor (local.get $digest) (call $exec_bytecode_vm (i32.const 16384) (i32.const 16384)))
            (i64.const 0x100000001b3)))
        (local.set $rep (i32.add (local.get $rep) (i32.const 1)))
        (br_if $reps (i32.lt_u (local.get $rep) (i32.const 3)))
      )

      (local.set $digest (call $hash_scratch_ram (local.get $digest)))
      (local.set $mode (i32.add (local.get $mode) (i32.const 1)))
      (br_if $modes (i32.lt_u (local.get $mode) (i32.const 4)))
    )

    ;; Run 64-way nested br_table protocol DFA over 64 KiB stream (2 passes)
    (call $init_protocol_stream (i32.const 65536) (i32.const 0x85ebca6b))
    (local.set $digest
      (i64.mul
        (i64.xor (local.get $digest) (call $run_protocol_dfa (i32.const 65536)))
        (i64.const 0x100000001b3)))
    (call $init_protocol_stream (i32.const 65536) (i32.const 0xc2b2ae35))
    (local.set $digest
      (i64.mul
        (i64.xor (local.get $digest) (call $run_protocol_dfa (i32.const 65536)))
        (i64.const 0x100000001b3)))

    (local.get $digest)
  )
)
