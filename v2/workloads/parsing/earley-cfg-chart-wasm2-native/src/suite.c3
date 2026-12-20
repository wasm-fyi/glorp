module earley;

// Grammar 1: Left-recursive arithmetic with unary optional sign (epsilon production)
// Terminals: 1='id', 2='+', 3='-', 4='*', 5='/', 6='(', 7=')'
// Nonterminals: 32=E, 33=T, 34=F, 35=Sign
fn void build_arith_grammar(Grammar* g) {
    const uint TID = 1;
    const uint TPLUS = 2;
    const uint TMINUS = 3;
    const uint TMUL = 4;
    const uint TDIV = 5;
    const uint TLP = 6;
    const uint TRP = 7;

    const uint E = 32;
    const uint T = 33;
    const uint F = 34;
    const uint SIGN = 35;

    grammar_init(g, E);
    grammar_add_rule(g, E, { E, TPLUS, T });
    grammar_add_rule(g, E, { E, TMINUS, T });
    grammar_add_rule(g, E, { T });
    grammar_add_rule(g, T, { T, TMUL, F });
    grammar_add_rule(g, T, { T, TDIV, F });
    grammar_add_rule(g, T, { F });
    grammar_add_rule(g, F, { SIGN, TLP, E, TRP });
    grammar_add_rule(g, F, { SIGN, TID });
    grammar_add_rule(g, SIGN, { TPLUS });
    grammar_add_rule(g, SIGN, { TMINUS });
    grammar_add_rule(g, SIGN, {}); // epsilon
    grammar_finalize(g);
}

// Grammar 2: Ambiguous dangling-else imperative grammar
// Terminals: 1=if, 2=then, 3=else, 4=id, 5='=', 6='{', 7='}', 8=';'
// Nonterminals: 32=Stmt, 33=StmtList, 34=Expr
fn void build_dangling_else_grammar(Grammar* g) {
    const uint TIF = 1;
    const uint TTHEN = 2;
    const uint TELSE = 3;
    const uint TID = 4;
    const uint TEQ = 5;
    const uint TLB = 6;
    const uint TRB = 7;
    const uint TSEMI = 8;

    const uint STMT = 32;
    const uint SLIST = 33;
    const uint EXPR = 34;

    grammar_init(g, STMT);
    grammar_add_rule(g, STMT, { TIF, EXPR, TTHEN, STMT });
    grammar_add_rule(g, STMT, { TIF, EXPR, TTHEN, STMT, TELSE, STMT });
    grammar_add_rule(g, STMT, { TID, TEQ, EXPR });
    grammar_add_rule(g, STMT, { TLB, SLIST, TRB });
    grammar_add_rule(g, SLIST, { STMT, TSEMI, SLIST });
    grammar_add_rule(g, SLIST, { STMT });
    grammar_add_rule(g, SLIST, {}); // epsilon
    grammar_add_rule(g, EXPR, { EXPR, TID }); // harmless pair/id expression or simple
    grammar_add_rule(g, EXPR, { TID });
    grammar_finalize(g);
}

// Grammar 3: Aycock-Horspool indirect nullable chain & mutual left recursion
// S -> A B C d
// A -> B a | eps
// B -> C b | A | eps
// C -> c | eps
// Terminals: 1='a', 2='b', 3='c', 4='d'
fn void build_nullable_chain_grammar(Grammar* g) {
    const uint TA = 1;
    const uint TB = 2;
    const uint TC = 3;
    const uint TD = 4;

    const uint S = 32;
    const uint A = 33;
    const uint B = 34;
    const uint C = 35;

    grammar_init(g, S);
    grammar_add_rule(g, S, { A, B, C, TD });
    grammar_add_rule(g, A, { B, TA });
    grammar_add_rule(g, A, {});
    grammar_add_rule(g, B, { C, TB });
    grammar_add_rule(g, B, { A });
    grammar_add_rule(g, B, {});
    grammar_add_rule(g, C, { TC });
    grammar_add_rule(g, C, {});
    grammar_finalize(g);
}

// Grammar 4: Catalan ambiguous grammar S -> S S | a, plus palindrome P -> a P a | b P b | a | b | eps
// Terminals: 1='a', 2='b'
fn void build_catalan_grammar(Grammar* g) {
    const uint TA = 1;
    const uint S = 32;
    grammar_init(g, S);
    grammar_add_rule(g, S, { S, S });
    grammar_add_rule(g, S, { TA });
    grammar_finalize(g);
}
