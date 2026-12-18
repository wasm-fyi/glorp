/// Module 1: ES2022 Class Hierarchy, Private Fields, Getters/Setters, Computed Methods,
/// Destructuring & Semicolon-Free Style (heavy ASI!)
pub const MOD_CLASSES_ASI =
    \\class Emitter {
    \\  #listeners = []
    \\  static totalInstances = 0
    \\
    \\  constructor(name = "default") {
    \\    this.name = name
    \\    Emitter.totalInstances++
    \\  }
    \\
    \\  get count() {
    \\    return this.#listeners.length
    \\  }
    \\
    \\  on(event, handler) {
    \\    this.#listeners.push({ event, handler })
    \\    return this
    \\  }
    \\
    \\  emit(event, ...payload) {
    \\    let fired = 0
    \\    for (const { event: ev, handler } of this.#listeners) {
    \\      if (ev === event) {
    \\        handler(...payload)
    \\        fired++
    \\      }
    \\    }
    \\    return fired
    \\  }
    \\}
    \\
    \\class Scheduler extends Emitter {
    \\  #queue = []
    \\  #running = false
    \\
    \\  constructor(name, { maxBatch = 16, retryLimit = 3 } = {}) {
    \\    super(name)
    \\    this.maxBatch = maxBatch
    \\    this.retryLimit = retryLimit
    \\  }
    \\
    \\  set running(flag) {
    \\    this.#running = !!flag
    \\  }
    \\
    \\  get running() {
    \\    return this.#running
    \\  }
    \\
    \\  ["enqueue"](task, priority = 0) {
    \\    const entry = { task, priority, retries: 0 }
    \\    this.#queue.push(entry)
    \\    return this.#queue.length
    \\  }
    \\
    \\  async drain(ctx) {
    \\    this.#running = true
    \\    let processed = 0
    \\    try {
    \\      while (this.#queue.length > 0 && processed < this.maxBatch) {
    \\        const [first, ...rest] = this.#queue
    \\        this.#queue = rest
    \\        const result = await first?.task?.(ctx) ?? null
    \\        this.emit("done", result, processed)
    \\        processed++
    \\      }
    \\    } catch ({ message = "unknown" }) {
    \\      this.emit("error", message)
    \\    } finally {
    \\      this.#running = false
    \\    }
    \\    return processed
    \\  }
    \\}
;

/// Module 2: Arrow Functions, Cover Grammar, Nested Destructuring, Closures & Template Literals
pub const MOD_ARROWS_DESTRUCT =
    \\const compose = (...fns) => x => fns.reduceRight((acc, fn) => fn(acc), x);
    \\
    \\const makePipeline = (baseScale = 1, { bias = 0, clamp: [lo = 0, hi = 100] = [] } = {}) => {
    \\  let calls = 0;
    \\  const normalize = (v) => {
    \\    calls++;
    \\    const scaled = (v * baseScale + bias) ** 2 ** 1;
    \\    return scaled < lo ? lo : scaled > hi ? hi : scaled;
    \\  };
    \\  const format = (label, raw) => {
    \\    const val = normalize(raw);
    \\    return `${label}[#${calls}]: ${val} (raw=${raw ?? 0})`;
    \\  };
    \\  return {
    \\    normalize,
    \\    format,
    \\    stats: () => ({ calls, baseScale, bias, lo, hi })
    \\  };
    \\};
    \\
    \\const mergeRecords = (primary, secondary = {}) => {
    \\  const { id, meta: { tag = "v1", weights: [w0 = 1, , w2 = 3, ...extra] = [] } = {}, ...rest } = primary;
    \\  const combined = { ...rest, ...secondary, id, tag, score: w0 * 10 + w2 * 5 + extra.length };
    \\  return combined?.score ?? -1;
    \\};
    \\
    \\const asyncFetchAll = async (urls, fetcher) => {
    \\  const results = [];
    \\  for (const [idx, url] of urls.entries()) {
    \\    const res = await fetcher?.(url, idx);
    \\    results.push(res?.body ?? `empty:${idx}`);
    \\  }
    \\  return results;
    \\};
;

/// Module 3: Automatic Semicolon Insertion (ASI), Restricted Productions,
/// Multi-line Comment LineTerminator ASI, Switch/Case, Labeled Loops & Pratt Precedence
pub const MOD_ASI_PRATT =
    \\function asiShowcase(a, b, items) {
    \\  let x = a
    \\  ++b
    \\  let y = x /* comment containing
    \\  a newline triggers ASI! */ b
    \\  let z = (a + b * 3 - 4 / 2) << 1 | (a & 0xFF) ^ (~b >>> 1)
    \\  let power = 2 ** 3 ** 2
    \\  let acc = z + power + y
    \\
    \\  outer: for (let i = 0; i < items.length; i++) {
    \\    switch (items[i] % 4) {
    \\      case 0:
    \\        acc += i * 2
    \\        break
    \\      case 1:
    \\        acc -= i
    \\        continue
    \\        outer
    \\      case 2: {
    \\        let j = 0
    \\        do {
    \\          acc += j
    \\          j++
    \\        } while (j < 3)
    \\        acc += 7
    \\        break
    \\      }
    \\      default:
    \\        acc ^= 0x55
    \\    }
    \\  }
    \\
    \\  if (acc < 0) {
    \\    return
    \\    acc + 999
    \\  }
    \\  return acc
    \\}
    \\
    \\function forInAndBitwise(obj) {
    \\  var sum = 0
    \\  for (var k in obj) {
    \\    if (k in obj && typeof obj[k] === "number") {
    \\      sum += obj[k]
    \\    }
    \\  }
    \\  return sum
    \\}
;

/// Module 4: Lexical Scope, Hoisting, Closures, Shadowing & Deliberate Diagnostic Checks
/// Intentionally includes:
///   1. Valid hoisted `var` and hoisted `function` used before declaration
///   2. Multi-level closure captures & inner lexical shadowing
///   3. Hoist conflict: `let conflictVar = 1; { var conflictVar = 2; }`
///   4. TDZ violation: `let early = tdzTarget + 1; let tdzTarget = 5;`
///   5. Const reassignment: `const FIXED = 10; FIXED = 20;`
pub const MOD_SCOPE_HOIST =
    \\function hoistAndScopeCheck(seed) {
    \\  // Valid hoisted function & var references before declaration
    \\  const pre = helper(seed) + hoistedVal;
    \\  var hoistedVal = 42;
    \\  function helper(n) {
    \\    return n * 3 + 1;
    \\  }
    \\
    \\  // Closure capturing outer parameter `seed` and local `pre`
    \\  const makeAdder = (delta) => {
    \\    let total = pre + seed + delta;
    \\    return (step) => {
    \\      total += step;
    \\      return total;
    \\    };
    \\  };
    \\
    \\  // Shadowing outer `pre` inside a nested block (legal!)
    \\  {
    \\    const pre = 99;
    \\    const inner = makeAdder(pre);
    \\    hoistedVal += inner(5);
    \\  }
    \\
    \\  // Deliberate diagnostic #1: `var` hoisting crosses enclosing `let` -> hoist_conflict!
    \\  {
    \\    let conflictVar = 1;
    \\    {
    \\      var conflictVar = 2;
    \\    }
    \\    hoistedVal += conflictVar;
    \\  }
    \\
    \\  // Deliberate diagnostic #2: TDZ access before `let` initialization -> tdz_violation!
    \\  {
    \\    const early = tdzTarget + 1;
    \\    let tdzTarget = 5;
    \\    hoistedVal += early + tdzTarget;
    \\  }
    \\
    \\  // Deliberate diagnostic #3: Reassigning a `const` binding -> const_reassignment!
    \\  {
    \\    const FIXED = 10;
    \\    FIXED = 20;
    \\    hoistedVal += FIXED;
    \\  }
    \\
    \\  return hoistedVal;
    \\}
;
