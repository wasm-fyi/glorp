module term;

const usz MAX_TERMS = 4096;

enum TermKind : char {
    TK_VAR,
    TK_ABS,
    TK_APP,
    TK_MARKER
}

struct Term {
    TermKind kind;
    uint a; // VAR: De Bruijn index; ABS: body id; APP: fn id; MARKER: marker id
    uint b; // APP: arg id
}

Term[MAX_TERMS] g_terms;
uint g_term_count = 0;

fn void reset_terms() {
    g_term_count = 0;
}

fn uint mk_var(uint idx) {
    uint id = g_term_count++;
    g_terms[id] = { TK_VAR, idx, 0 };
    return id;
}

fn uint mk_abs(uint body) {
    uint id = g_term_count++;
    g_terms[id] = { TK_ABS, body, 0 };
    return id;
}

fn uint mk_app(uint f, uint arg) {
    uint id = g_term_count++;
    g_terms[id] = { TK_APP, f, arg };
    return id;
}

fn uint mk_marker(uint mid) {
    uint id = g_term_count++;
    g_terms[id] = { TK_MARKER, mid, 0 };
    return id;
}

fn uint mk_app2(uint f, uint a, uint b) {
    return mk_app(mk_app(f, a), b);
}

fn uint mk_app3(uint f, uint a, uint b, uint c) {
    return mk_app(mk_app2(f, a, b), c);
}

fn uint mk_church_nat(uint n) {
    // \f. \x. f (f (... x))
    uint body = mk_var(0);
    for (uint i = 0; i < n; i++) {
        body = mk_app(mk_var(1), body);
    }
    return mk_abs(mk_abs(body));
}
