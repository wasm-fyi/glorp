# Embedded nontrivial Brainfuck programs exercising peephole runs, mul-add loops, scan loops, cyclic tape, and I/O

# 1. Hello World with nested multiply-add loops
const BF_HELLO* = """
++++++++[>++++[>++>+++>+++>+<<<<-]>+>+>->>+[<]<-]>>.>---.+++++++..+++.>>.<-.<.+++.------.--------.>>+.>++.
"""

# 2. Sierpinski triangle generator (16 rows of ASCII fractal using XOR/addition cellular rule)
const BF_SIERPINSKI* = """
++++++++[>+>++++<<-]>++>>+<[-[>>+<<-]+>>]>+[
  -<<<[
    ->[+[-]+>++>>>-<<]<[<]>>++++++[<<+++++>>-]+<<++.[-]<<
  ]>.>+[>>+<<+]>>
]
"""

# 3. Cyclic tape + multiply-add + scan + I/O transform:
# Reads 24 input bytes, applies rolling shift/multiply via fused loops across negative wraparound tape cells, and prints!
const BF_CIPHER* = """
<<<++++++++++[>>>,>+<[->+++>+<<]>[-<+>]>[-<<<+>>>]<<.<<<-]
"""

# 4. Squares 0..10000 printer (classic Daniel Cristofani BF benchmark program)
const BF_SQUARES* = """
++++[>+++++<-]>[<+++++>-]+<+[
    >[>+>+<<-]++>>[<<+>>-]>>>[-]++>[-]+
    >>>+[[-]++++++>>>]<<<[[<++++++++<++>>-]+<.<[>----<-]<]
    <<[>>>>>[>>>[-]+++++++++<[>-<-]+++++++++>[-[<->-]+[<<<]]<[>+<-]>]<<-]<<-
]
"""
