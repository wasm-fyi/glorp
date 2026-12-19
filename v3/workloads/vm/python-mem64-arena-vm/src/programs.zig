/// Five substantive Python-subset benchmark programs compiled and executed
/// on the memory64 direct-threaded bytecode VM.

/// 1. Inverted Index, Term-Frequency Analytics & Ranking over Multi-Doc Corpus
pub const PROG_INVERTED_INDEX =
    \\docs = [
    \\    "wasm memory sixtyfour arena dispatch tailcall bytecode virtual machine",
    \\    "python dict hash perturbation probe list slice tuple object graph",
    \\    "bytecode virtual machine compiler parser lexer token frame stack",
    \\    "memory arena allocator sweep mark garbage collector object graph",
    \\    "tailcall direct threaded dispatch opcode handler virtual machine",
    \\    "python compiler parser ast bytecode dict list tuple slice sort",
    \\    "graph dijkstra heap priority queue shortest path edge weight",
    \\    "wasm bytecode memory sixtyfour tailcall dispatch arena allocator"
    \\]
    \\
    \\inv = {}
    \\tf_total = {}
    \\doc_id = 0
    \\for doc in docs:
    \\    words = doc.split(" ")
    \\    seen = {}
    \\    for w in words:
    \\        tf_total[w] = tf_total.get(w, 0) + 1
    \\        if w not in inv:
    \\            inv[w] = []
    \\        if w not in seen:
    \\            inv[w].append(doc_id)
    \\            seen[w] = 1
    \\    doc_id += 1
    \\
    \\# Query scoring: sum of TF * DF^2 weighted by hash
    \\queries = ["virtual", "machine", "bytecode", "memory", "tailcall", "python", "dict", "graph", "arena", "dispatch"]
    \\scores = []
    \\for q in queries:
    \\    postings = inv.get(q, [])
    \\    df = len(postings)
    \\    tf = tf_total.get(q, 0)
    \\    sc = tf * 100 + df * df * 17 + sum(postings) * 13
    \\    scores.append((sc, q))
    \\
    \\ranked = sorted(scores)
    \\acc = 0
    \\rank = 1
    \\for sc, term in ranked:
    \\    acc = acc * 31 + sc * rank + len(term) * 7 + (hash(term) & 65535)
    \\    rank += 1
    \\
    \\# Exercise dict pop & mutation
    \\removed = 0
    \\for k in inv.keys():
    \\    if tf_total.get(k, 0) == 1:
    \\        inv.pop(k, None)
    \\        removed += 1
    \\
    \\RESULT = acc + removed * 997 + len(inv) * 37
    \\
;

/// 2. Dijkstra Shortest Path + Binary Min-Heap + Connected Components on Weighted Graph
pub const PROG_DIJKSTRA_GRAPH =
    \\def heap_push(h, item):
    \\    h.append(item)
    \\    i = len(h) - 1
    \\    while i > 0:
    \\        p = (i - 1) // 2
    \\        if h[i] < h[p]:
    \\            tmp = h[i]
    \\            h[i] = h[p]
    \\            h[p] = tmp
    \\            i = p
    \\        else:
    \\            break
    \\
    \\def heap_pop(h):
    \\    top = h[0]
    \\    last = h.pop()
    \\    if len(h) > 0:
    \\        h[0] = last
    \\        n = len(h)
    \\        i = 0
    \\        while True:
    \\            l = 2 * i + 1
    \\            r = 2 * i + 2
    \\            s = i
    \\            if l < n and h[l] < h[s]:
    \\                s = l
    \\            if r < n and h[r] < h[s]:
    \\                s = r
    \\            if s != i:
    \\                tmp = h[i]
    \\                h[i] = h[s]
    \\                h[s] = tmp
    \\                i = s
    \\            else:
    \\                break
    \\    return top
    \\
    \\def build_graph(n):
    \\    g = {}
    \\    for u in range(n):
    \\        g[u] = []
    \\    for u in range(n):
    \\        v1 = (u + 1) % n
    \\        v2 = (u * 3 + 7) % n
    \\        v3 = (u * 5 + 11) % n
    \\        w1 = (u * 17 + 5) % 29 + 1
    \\        w2 = (u * 23 + 13) % 41 + 2
    \\        w3 = (u * 31 + 3) % 53 + 3
    \\        g[u].append((v1, w1))
    \\        g[u].append((v2, w2))
    \\        g[u].append((v3, w3))
    \\    return g
    \\
    \\def dijkstra(g, n, src):
    \\    INF = 1000000000
    \\    dist = [INF] * n
    \\    dist[src] = 0
    \\    pq = []
    \\    heap_push(pq, (0, src))
    \\    while len(pq) > 0:
    \\        d, u = heap_pop(pq)
    \\        if d > dist[u]:
    \\            continue
    \\        for v, w in g[u]:
    \\            nd = d + w
    \\            if nd < dist[v]:
    \\                dist[v] = nd
    \\                heap_push(pq, (nd, v))
    \\    return dist
    \\
    \\N = 48
    \\G = build_graph(N)
    \\total = 0
    \\for src in range(0, N, 6):
    \\    ds = dijkstra(G, N, src)
    \\    s = 0
    \\    for idx, val in enumerate(ds):
    \\        s = s + val * (idx + 1)
    \\    total = total * 131 + s
    \\RESULT = total
    \\
;

/// 3. OOP Expression AST Hierarchy with Inheritance, Polymorphism & Try/Except Recovery
pub const PROG_OOP_AST_EVAL =
    \\class Expr:
    \\    def eval(self, env):
    \\        return 0
    \\
    \\class Lit(Expr):
    \\    def __init__(self, v):
    \\        self.v = v
    \\    def eval(self, env):
    \\        return self.v
    \\
    \\class Var(Expr):
    \\    def __init__(self, name):
    \\        self.name = name
    \\    def eval(self, env):
    \\        if self.name not in env:
    \\            raise 404
    \\        return env[self.name]
    \\
    \\class BinOp(Expr):
    \\    def __init__(self, op, lhs, rhs):
    \\        self.op = op
    \\        self.lhs = lhs
    \\        self.rhs = rhs
    \\    def eval(self, env):
    \\        a = self.lhs.eval(env)
    \\        b = self.rhs.eval(env)
    \\        if self.op == 1:
    \\            return a + b
    \\        elif self.op == 2:
    \\            return a - b
    \\        elif self.op == 3:
    \\            return a * b
    \\        elif self.op == 4:
    \\            return a // b
    \\        else:
    \\            return a ^ b
    \\
    \\class Let(Expr):
    \\    def __init__(self, name, rhs, body):
    \\        self.name = name
    \\        self.rhs = rhs
    \\        self.body = body
    \\    def eval(self, env):
    \\        val = self.rhs.eval(env)
    \\        had = self.name in env
    \\        old = env.get(self.name, 0)
    \\        env[self.name] = val
    \\        res = self.body.eval(env)
    \\        if had:
    \\            env[self.name] = old
    \\        else:
    \\            env.pop(self.name, None)
    \\        return res
    \\
    \\def build_tree(depth, seed):
    \\    if depth <= 0:
    \\        r = seed % 4
    \\        if r == 0:
    \\            return Var("x")
    \\        elif r == 1:
    \\            return Var("y")
    \\        elif r == 2:
    \\            return Var("z")
    \\        else:
    \\            return Lit((seed * 7 + 3) % 19 - 5)
    \\    op = (seed % 5) + 1
    \\    l = build_tree(depth - 1, seed * 3 + 1)
    \\    r = build_tree(depth - 1, seed * 5 + 2)
    \\    return BinOp(op, l, r)
    \\
    \\acc = 0
    \\errs = 0
    \\for i in range(1, 36):
    \\    env = {"x": i * 3 + 1, "y": (i % 7) - 3, "z": i * 2 + 5}
    \\    tree = Let("x", BinOp(1, Var("x"), Lit(i)), build_tree(4, i * 11 + 7))
    \\    if not isinstance(tree, Expr):
    \\        raise 500
    \\    try:
    \\        v = tree.eval(env)
    \\        acc = acc * 37 + v
    \\    except code:
    \\        errs += 1
    \\        acc = acc * 37 + code * 13 + i
    \\
    \\# Also test explicit missing-variable exception across frames
    \\try:
    \\    bad = BinOp(1, Var("missing_key"), Lit(9))
    \\    acc += bad.eval({"x": 1})
    \\except code:
    \\    errs += 1
    \\    acc = acc * 37 + code
    \\
    \\RESULT = acc + errs * 10007
    \\
;

/// 4. Dynamic Programming (0/1 Knapsack + Edit Distance) & Recursive Mergesort
pub const PROG_DP_SORT =
    \\def mergesort(arr):
    \\    n = len(arr)
    \\    if n <= 1:
    \\        return arr
    \\    mid = n // 2
    \\    left = mergesort(arr[:mid])
    \\    right = mergesort(arr[mid:])
    \\    out = []
    \\    i = 0
    \\    j = 0
    \\    nl = len(left)
    \\    nr = len(right)
    \\    while i < nl and j < nr:
    \\        if left[i] <= right[j]:
    \\            out.append(left[i])
    \\            i += 1
    \\        else:
    \\            out.append(right[j])
    \\            j += 1
    \\    while i < nl:
    \\        out.append(left[i])
    \\        i += 1
    \\    while j < nr:
    \\        out.append(right[j])
    \\        j += 1
    \\    return out
    \\
    \\def knapsack(weights, values, cap):
    \\    dp = [0] * (cap + 1)
    \\    n = len(weights)
    \\    for i in range(n):
    \\        w = weights[i]
    \\        v = values[i]
    \\        c = cap
    \\        while c >= w:
    \\            cand = dp[c - w] + v
    \\            if cand > dp[c]:
    \\                dp[c] = cand
    \\            c -= 1
    \\    return dp[cap]
    \\
    \\def edit_dist(s1, s2):
    \\    m = len(s1)
    \\    n = len(s2)
    \\    prev = list(range(n + 1))
    \\    for i in range(1, m + 1):
    \\        curr = [i] + [0] * n
    \\        c1 = s1[i - 1]
    \\        for j in range(1, n + 1):
    \\            cost = 0
    \\            if c1 != s2[j - 1]:
    \\                cost = 1
    \\            curr[j] = min(prev[j] + 1, curr[j - 1] + 1, prev[j - 1] + cost)
    \\        prev = curr
    \\    return prev[n]
    \\
    \\# Generate deterministic pseudo-random array and mergesort it
    \\arr = []
    \\x = 1234567
    \\for k in range(160):
    \\    x = (x * 1103515245 + 12345) & 0x7fffffff
    \\    arr.append(x % 10000)
    \\sarr = mergesort(arr)
    \\sort_hash = 0
    \\for idx, v in enumerate(sarr):
    \\    sort_hash = sort_hash * 31 + v * (idx + 1)
    \\
    \\weights = [7, 11, 13, 17, 19, 23, 29, 31, 5, 9, 14, 21, 8, 12, 16, 25]
    \\values  = [19, 31, 37, 53, 59, 71, 89, 97, 13, 29, 43, 67, 23, 35, 47, 79]
    \\ks1 = knapsack(weights, values, 85)
    \\ks2 = knapsack(weights, values, 140)
    \\
    \\ed1 = edit_dist("webassembly_memory64_arena", "wasm_mem64_tailcall_arena")
    \\ed2 = edit_dist("direct_threaded_dispatch", "bytecode_opcode_dispatch")
    \\
    \\RESULT = sort_hash + ks1 * 1009 + ks2 * 2017 + ed1 * 313 + ed2 * 617
    \\
;

/// 5. 64-bit Arena Object Churn, Dict/List Mutation & Explicit GC Cycles
pub const PROG_ARENA_GC_STRESS =
    \\def make_record(i):
    \\    d = {"id": i, "tag": "rec_" + str(i % 17), "vals": [i, i * 2, i * 3, i ^ 0x55]}
    \\    return d
    \\
    \\table = {}
    \\acc = 0
    \\for round in range(6):
    \\    batch = []
    \\    for i in range(40):
    \\        k = round * 40 + i
    \\        rec = make_record(k)
    \\        batch.append(rec)
    \\        table[k] = rec["vals"][2] + len(rec["tag"])
    \\    # Drop half the old entries to create garbage and run GC
    \\    for i in range(0, 40, 2):
    \\        old_k = (round - 1) * 40 + i
    \\        if old_k in table:
    \\            acc += table.pop(old_k, 0)
    \\    reclaimed = gc_collect()
    \\    acc = acc * 17 + reclaimed + len(table) * 13
    \\
    \\for k, v in table.items():
    \\    acc = acc + k * 3 + v
    \\RESULT = acc
    \\
;
