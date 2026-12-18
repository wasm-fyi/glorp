module grammars;

import peg;

@nogc nothrow:

// Grammar 1: Context-sensitive a^n b^n c^n using PEG lookahead predicates (& / !)
// A <- 'a' A? 'b'
// B <- 'b' B? 'c'
// S <- &(A !'b') 'a'+ B !.
void buildAnBnCnGrammar(PegGrammar* g) {
    pegGrammarReset(g);
    g.ruleCount = 3;
    // Rule 0 = S, Rule 1 = A, Rule 2 = B
    g.ruleRoot[1] = pegSeq3(g,
        pegLit(g, "a"),
        pegUnary(g, PegOp.OPT, pegRuleRef(g, 1)),
        pegLit(g, "b")
    );
    g.ruleRoot[2] = pegSeq3(g,
        pegLit(g, "b"),
        pegUnary(g, PegOp.OPT, pegRuleRef(g, 2)),
        pegLit(g, "c")
    );
    g.ruleRoot[0] = pegSeq4(g,
        pegUnary(g, PegOp.AND, pegSeq2(g, pegRuleRef(g, 1), pegUnary(g, PegOp.NOT, pegLit(g, "b")))),
        pegUnary(g, PegOp.PLUS, pegLit(g, "a")),
        pegRuleRef(g, 2),
        pegUnary(g, PegOp.NOT, pegAny(g))
    );
}

// Grammar 2: Pathological backtracking test (exponential without Packrat memoization, O(N) with it)
// P <- 'a' P 'a' / 'a' P 'b' / 'a'
// S <- &(P '!') P '!' / P* '!'
void buildBacktrackStressGrammar(PegGrammar* g) {
    pegGrammarReset(g);
    g.ruleCount = 2;
    g.ruleRoot[1] = pegChoice3(g,
        pegSeq3(g, pegLit(g, "a"), pegRuleRef(g, 1), pegLit(g, "a")),
        pegSeq3(g, pegLit(g, "a"), pegRuleRef(g, 1), pegLit(g, "b")),
        pegLit(g, "a")
    );
    g.ruleRoot[0] = pegChoice2(g,
        pegSeq3(g, pegUnary(g, PegOp.AND, pegSeq2(g, pegRuleRef(g, 1), pegLit(g, "!"))), pegRuleRef(g, 1), pegLit(g, "!")),
        pegSeq2(g, pegUnary(g, PegOp.STAR, pegRuleRef(g, 1)), pegLit(g, "!"))
    );
}

// Grammar 3: Structured Config/JSON-like DSL with keyword boundary predicates (`!(kw !id)`)
// Rules:
//  0: Doc <- WS Stmt+ EOF
//  1: WS  <- ([ \t\r\n] / Comment)*
//  2: Comment <- '#' (!'\n' .)*
//  3: Stmt <- KW_LET Ident '=' Value ';'
//  4: KW_LET <- 'let' !IdCont WS
//  5: Ident <- !Keyword [a-zA-Z_] IdCont* WS
//  6: IdCont <- [a-zA-Z0-9_]
//  7: Keyword <- ('let' / 'true' / 'false' / 'null') !IdCont
//  8: Value <- Obj / Arr / Str / Num / BoolNull / Ident
//  9: Obj <- '{' WS (Pair (',' WS Pair)*)? '}' WS
// 10: Pair <- (Str / Ident) ':' WS Value
// 11: Arr <- '[' WS (Value (',' WS Value)*)? ']' WS
// 12: Str <- '"' ('\\' . / !'"' .)* '"' WS
// 13: Num <- '-'? [0-9]+ ('.' [0-9]+)? WS
// 14: BoolNull <- ('true' / 'false' / 'null') !IdCont WS
// 15: EOF <- !.
void buildConfigDslGrammar(PegGrammar* g) {
    pegGrammarReset(g);
    g.ruleCount = 16;
    for (int i = 0; i < 16; i++) g.ruleCapture[i] = (i == 0 || i == 3 || i == 5 || i == 9 || i == 10 || i == 11 || i == 12 || i == 13 || i == 14);

    // 1: WS
    short wsChar = pegChoice2(g,
        pegChoice2(g, pegLit(g, " "), pegLit(g, "\t")),
        pegChoice2(g, pegLit(g, "\r"), pegLit(g, "\n"))
    );
    g.ruleRoot[1] = pegUnary(g, PegOp.STAR, pegChoice2(g, wsChar, pegRuleRef(g, 2)));

    // 2: Comment <- '#' (!'\n' .)*
    g.ruleRoot[2] = pegSeq2(g,
        pegLit(g, "#"),
        pegUnary(g, PegOp.STAR, pegSeq2(g, pegUnary(g, PegOp.NOT, pegLit(g, "\n")), pegAny(g)))
    );

    // 6: IdCont <- [a-z] / [A-Z] / [0-9] / '_'
    short alpha = pegChoice3(g, pegRange(g, 'a', 'z'), pegRange(g, 'A', 'Z'), pegLit(g, "_"));
    g.ruleRoot[6] = pegChoice2(g, alpha, pegRange(g, '0', '9'));

    // 7: Keyword
    short kwWords = pegChoice2(g,
        pegChoice2(g, pegLit(g, "let"), pegLit(g, "true")),
        pegChoice2(g, pegLit(g, "false"), pegLit(g, "null"))
    );
    g.ruleRoot[7] = pegSeq2(g, kwWords, pegUnary(g, PegOp.NOT, pegRuleRef(g, 6)));

    // 4: KW_LET
    g.ruleRoot[4] = pegSeq3(g, pegLit(g, "let"), pegUnary(g, PegOp.NOT, pegRuleRef(g, 6)), pegRuleRef(g, 1));

    // 5: Ident
    short alpha2 = pegChoice3(g, pegRange(g, 'a', 'z'), pegRange(g, 'A', 'Z'), pegLit(g, "_"));
    g.ruleRoot[5] = pegSeq4(g,
        pegUnary(g, PegOp.NOT, pegRuleRef(g, 7)),
        alpha2,
        pegUnary(g, PegOp.STAR, pegRuleRef(g, 6)),
        pegRuleRef(g, 1)
    );

    // 12: Str
    short strChar = pegChoice2(g,
        pegSeq2(g, pegLit(g, "\\"), pegAny(g)),
        pegSeq2(g, pegUnary(g, PegOp.NOT, pegLit(g, "\"")), pegAny(g))
    );
    g.ruleRoot[12] = pegSeq4(g, pegLit(g, "\""), pegUnary(g, PegOp.STAR, strChar), pegLit(g, "\""), pegRuleRef(g, 1));

    // 13: Num
    g.ruleRoot[13] = pegSeq4(g,
        pegUnary(g, PegOp.OPT, pegLit(g, "-")),
        pegUnary(g, PegOp.PLUS, pegRange(g, '0', '9')),
        pegUnary(g, PegOp.OPT, pegSeq2(g, pegLit(g, "."), pegUnary(g, PegOp.PLUS, pegRange(g, '0', '9')))),
        pegRuleRef(g, 1)
    );

    // 14: BoolNull
    short bnWords = pegChoice3(g, pegLit(g, "true"), pegLit(g, "false"), pegLit(g, "null"));
    g.ruleRoot[14] = pegSeq3(g, bnWords, pegUnary(g, PegOp.NOT, pegRuleRef(g, 6)), pegRuleRef(g, 1));

    // 10: Pair
    g.ruleRoot[10] = pegSeq4(g,
        pegChoice2(g, pegRuleRef(g, 12), pegRuleRef(g, 5)),
        pegLit(g, ":"),
        pegRuleRef(g, 1),
        pegRuleRef(g, 8)
    );

    // 9: Obj
    short pairList = pegSeq2(g,
        pegRuleRef(g, 10),
        pegUnary(g, PegOp.STAR, pegSeq3(g, pegLit(g, ","), pegRuleRef(g, 1), pegRuleRef(g, 10)))
    );
    g.ruleRoot[9] = pegSeq4(g,
        pegLit(g, "{"),
        pegRuleRef(g, 1),
        pegUnary(g, PegOp.OPT, pairList),
        pegSeq2(g, pegLit(g, "}"), pegRuleRef(g, 1))
    );

    // 11: Arr
    short valList = pegSeq2(g,
        pegRuleRef(g, 8),
        pegUnary(g, PegOp.STAR, pegSeq3(g, pegLit(g, ","), pegRuleRef(g, 1), pegRuleRef(g, 8)))
    );
    g.ruleRoot[11] = pegSeq4(g,
        pegLit(g, "["),
        pegRuleRef(g, 1),
        pegUnary(g, PegOp.OPT, valList),
        pegSeq2(g, pegLit(g, "]"), pegRuleRef(g, 1))
    );

    // 8: Value
    short v1 = pegChoice3(g, pegRuleRef(g, 9), pegRuleRef(g, 11), pegRuleRef(g, 12));
    short v2 = pegChoice3(g, pegRuleRef(g, 13), pegRuleRef(g, 14), pegRuleRef(g, 5));
    g.ruleRoot[8] = pegChoice2(g, v1, v2);

    // 3: Stmt <- KW_LET Ident '=' WS Value ';' WS
    g.ruleRoot[3] = pegSeq4(g,
        pegRuleRef(g, 4),
        pegRuleRef(g, 5),
        pegSeq2(g, pegLit(g, "="), pegRuleRef(g, 1)),
        pegSeq3(g, pegRuleRef(g, 8), pegLit(g, ";"), pegRuleRef(g, 1))
    );

    // 15: EOF
    g.ruleRoot[15] = pegUnary(g, PegOp.NOT, pegAny(g));

    // 0: Doc
    g.ruleRoot[0] = pegSeq3(g, pegRuleRef(g, 1), pegUnary(g, PegOp.PLUS, pegRuleRef(g, 3)), pegRuleRef(g, 15));
}
