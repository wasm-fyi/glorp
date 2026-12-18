module krivine;
import term;
import mem;

const usz MAX_ENVS = 131072;
const usz STACK_CAP = 1024;
const int ENV_NIL = -1;

struct Closure {
    uint term_id;
    int env_id;
}

struct EnvNode {
    Closure head;
    int tail;
}

EnvNode[MAX_ENVS] g_envs;
uint g_env_count = 0;

Closure[STACK_CAP] g_stack;
uint g_sp = 0;
ulong g_steps = 0;
uint g_trapped = 0;

fn void reset_machine() {
    g_env_count = 0;
    g_sp = 0;
    g_steps = 0;
    g_trapped = 0;
}

fn int env_cons(Closure c, int tail) {
    if (g_env_count >= MAX_ENVS) {
        g_trapped = 1;
        return ENV_NIL;
    }
    int id = (int)g_env_count++;
    g_envs[id] = { c, tail };
    return id;
}

fn Closure env_lookup(int env_id, uint idx, bool* ok) {
    int cur = env_id;
    uint k = idx;
    while (k > 0 && cur != ENV_NIL) {
        cur = g_envs[cur].tail;
        k--;
    }
    if (cur == ENV_NIL) {
        *ok = false;
        return { 0, ENV_NIL };
    }
    *ok = true;
    return g_envs[cur].head;
}

// Run Krivine call-by-name abstract machine to Weak Head Normal Form (WHNF).
// Initial arguments can be pre-pushed onto g_stack (g_stack[g_sp - 1] = top/first arg).
fn Closure reduce_whnf(Closure start, uint max_steps) {
    Closure cur = start;
    uint step = 0;

    while (step < max_steps && g_trapped == 0) {
        step++;
        g_steps++;
        Term* t = &term::g_terms[cur.term_id];

        if (t.kind == TermKind.TK_APP) {
            if (g_sp >= STACK_CAP) {
                g_trapped = 2;
                break;
            }
            g_stack[g_sp++] = { t.b, cur.env_id };
            cur.term_id = t.a;
        } else if (t.kind == TermKind.TK_ABS) {
            if (g_sp == 0) {
                // Reached WHNF: lambda with empty spine stack
                return cur;
            }
            Closure arg = g_stack[--g_sp];
            cur.env_id = env_cons(arg, cur.env_id);
            cur.term_id = t.a;
        } else if (t.kind == TermKind.TK_VAR) {
            bool ok = false;
            Closure bound = env_lookup(cur.env_id, t.a, &ok);
            if (!ok) {
                // Free variable reached in WHNF
                return cur;
            }
            cur = bound;
        } else {
            // TK_MARKER: irreducible neutral atom in WHNF
            return cur;
        }
    }
    if (step >= max_steps) g_trapped = 3;
    return cur;
}

// Read back a Church numeral (t : \f.\x. f^n x) purely lazily using Krivine WHNF!
fn uint read_church_nat(Closure c, uint limit, bool* ok) {
    uint m_s = term::mk_marker(101);
    uint m_z = term::mk_marker(100);

    uint saved_sp = g_sp;
    // Push z first, then s on top
    g_stack[g_sp++] = { m_z, ENV_NIL };
    g_stack[g_sp++] = { m_s, ENV_NIL };

    Closure cur = reduce_whnf(c, 500000);
    uint count = 0;

    while (g_trapped == 0 && count <= limit) {
        Term* hd = &term::g_terms[cur.term_id];
        if (hd.kind == TermKind.TK_MARKER && hd.a == 100 && g_sp == saved_sp) {
            *ok = true;
            return count;
        }
        if (hd.kind == TermKind.TK_MARKER && hd.a == 101 && g_sp == saved_sp + 1) {
            count++;
            Closure next = g_stack[--g_sp];
            cur = reduce_whnf(next, 500000);
        } else {
            break;
        }
    }
    g_sp = saved_sp;
    *ok = false;
    return 0;
}

// Read back a Church boolean (\t.\f. t or \t.\f. f)
fn int read_church_bool(Closure c) {
    uint m_t = term::mk_marker(201);
    uint m_f = term::mk_marker(200);
    uint saved_sp = g_sp;
    g_stack[g_sp++] = { m_f, ENV_NIL };
    g_stack[g_sp++] = { m_t, ENV_NIL };
    Closure res = reduce_whnf(c, 100000);
    g_sp = saved_sp;
    Term* hd = &term::g_terms[res.term_id];
    if (hd.kind == TermKind.TK_MARKER && hd.a == 201) return 1;
    if (hd.kind == TermKind.TK_MARKER && hd.a == 200) return 0;
    return -1;
}

// Compute full beta-normal form structural hash by recursively reducing WHNF + spine args
fn ulong hash_normal_form(Closure c, uint depth, uint max_depth) {
    if (depth > max_depth || g_trapped != 0) return 0xBAD0;
    uint base_sp = g_sp;
    Closure whnf = reduce_whnf(c, 200000);
    if (g_trapped != 0) {
        g_sp = base_sp;
        return 0xBAD1;
    }

    Term* hd = &term::g_terms[whnf.term_id];
    if (hd.kind == TermKind.TK_ABS) {
        // Under a lambda: supply fresh marker (1000 + depth) and normalize body!
        uint m = term::mk_marker(1000 + depth);
        int ext_env = env_cons({ m, ENV_NIL }, whnf.env_id);
        ulong h = mem::fnv1a_u64(14695981039346656037, 0xAB5);
        return mem::fnv1a_u64(h, hash_normal_form({ hd.a, ext_env }, depth + 1, max_depth));
    }

    // Head is neutral (MARKER or free VAR); normalize all spine arguments stacked above base_sp!
    ulong h = mem::fnv1a_u64(14695981039346656037, (ulong)hd.kind);
    h = mem::fnv1a_u64(h, (ulong)hd.a);
    uint nargs = g_sp - base_sp;
    Closure[64] args;
    uint n = nargs <= 64 ? nargs : 64;
    for (uint i = 0; i < n; i++) {
        args[i] = g_stack[--g_sp];
    }
    g_sp = base_sp;
    h = mem::fnv1a_u64(h, (ulong)n);
    for (uint i = 0; i < n; i++) {
        h = mem::fnv1a_u64(h, hash_normal_form(args[i], depth + 1, max_depth));
    }
    return h;
}
