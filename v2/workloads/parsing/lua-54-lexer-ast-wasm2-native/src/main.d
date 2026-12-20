module main;

import lexer;
import ast;
import parser;

@nogc nothrow:

extern(C) void* memset(void* dst, int val, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    ubyte c = cast(ubyte)val;
    for (size_t i = 0; i < n; i++) d[i] = c;
    return dst;
}

extern(C) void* memcpy(void* dst, const(void)* src, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    const(ubyte)* s = cast(const(ubyte)*)src;
    for (size_t i = 0; i < n; i++) d[i] = s[i];
    return dst;
}

private ulong mix64(ulong h, ulong v) {
    h ^= v;
    h *= 1099511628211UL;
    return h;
}

extern(C) size_t strlen(const(char)* s) {
    size_t n = 0;
    while (s[n] != '\0') n++;
    return n;
}

private int cstrlen(const(char)* s) {
    return cast(int)strlen(s);
}

private ulong hashArena(const(AstArena)* a) {
    ulong h = 14695981039346656037UL;
    h = mix64(h, cast(ulong)a.nodeCount);
    h = mix64(h, cast(ulong)a.validGotos);
    h = mix64(h, cast(ulong)a.scopeViolations);
    h = mix64(h, cast(ulong)a.unresolvedGotos);
    for (int i = 0; i < a.nodeCount; i++) {
        auto n = a.nodes[i];
        h = mix64(h, (cast(ulong)n.kind << 48) ^ (cast(ulong)n.op << 32) ^ cast(ulong)n.auxHash);
        h = mix64(h, n.numVal ^ (cast(ulong)cast(uint)n.firstChild << 16) ^ cast(ulong)cast(uint)n.nextSibling);
    }
    return h;
}

private immutable char* KAT_LUA_VALID =
`--[==[ Multi-line Lua 5.4 long comment with nested [=[ ignored ]=] and [[brackets]] ]==]
local cfg <const> = {
  banner = [==[
    nested [=[inner]=] string and "quotes"
  ]==],
  scale = 0x1.8p+2,
  flags = (1 << 4) | (3 & 7) ~ 0x0f,
  pow = 2 ^ 3 ^ 2,
  msg = "hello\z
         world"
}

local function dispatch(n)
  local acc = 0
  local i = 1
  ::loop::
  if i > n then
    goto done
  end
  if (i // 2) * 2 == i then
    acc = acc + i ^ 2
    i = i + 1
    goto continue
  end
  acc = acc + (i * 3)
  i = i + 1
  ::continue::
  goto loop
  ::done::
  return function(x) return acc + x end, cfg.banner .. "!"
end

local fn <const>, tag <close> = dispatch(8)
return fn(cfg.flags), tag
`;

private immutable char* KAT_LUA_BAD_GOTO =
`do
  goto illegal_target
  local secret = 42
  ::illegal_target::
  secret = secret + 1
end
`;

private immutable char* CORPUS_SCRIPT_1 =
`local M = {}
local mt = {
  __add = function(a, b) return { x = a.x + b.x, y = a.y + b.y } end,
  __tostring = function(v) return [=[vec(]=] .. "ok" .. [=[)]=] end
}

function M.new(x, y)
  local self = { x = x or 0, y = y or 0 }
  return self
end

function M:dot(other)
  return self.x * other.x + self.y * other.y
end

for k = 1, 10, 2 do
  local p = M.new(k, k * 2)
  local q = M.new(k + 1, k - 1)
  local d = p:dot(q)
  if d < 0 then
    goto skip
  elseif d > 100 then
    break
  end
  ::skip::
end
return M
`;

private immutable char* CORPUS_SCRIPT_2 =
`local tmpl = [===[
SELECT id, name FROM nodes WHERE depth <= 4
]===]
local state = 0
local sum = 0
local step = 1
::s0::
if step > 12 then goto halt end
if state == 0 then
  sum = sum + (step << 1)
  state = 1
  step = step + 1
  goto s0
elseif state == 1 then
  sum = sum ^ (step * 7 + 3)
  state = 0
  step = step + 1
  goto s0
end
::halt::
repeat
  sum = sum - 1
until sum <= 100 or not (sum & 1 == 0)
return #tmpl + sum
`;

private LexerState gLex;
private AstArena gArena;

extern(C) ulong benchmark() {
    ulong digest = 14695981039346656037UL;

    // KAT 1: valid Lua 5.4 script with nested long brackets, <const>/<close>, closures, valid gotos
    lexLua54(&gLex, KAT_LUA_VALID, cstrlen(KAT_LUA_VALID));
    int errs1 = parseLua54(&gLex, &gArena);
    if (gLex.lexErrors != 0 || errs1 != 0 || gLex.longComments != 1 || gLex.longStrings != 1) {
        return 0xDEAD0001UL;
    }
    if (gArena.validGotos != 3 || gArena.scopeViolations != 0 || gArena.unresolvedGotos != 0) {
        return 0xDEAD0002UL;
    }
    digest = mix64(digest, hashArena(&gArena));

    // KAT 2: illegal goto jumping into scope of `local secret`
    lexLua54(&gLex, KAT_LUA_BAD_GOTO, cstrlen(KAT_LUA_BAD_GOTO));
    int errs2 = parseLua54(&gLex, &gArena);
    if (errs2 != 0 || gArena.scopeViolations != 1) {
        return 0xDEAD0003UL;
    }
    digest = mix64(digest, hashArena(&gArena));

    // Corpus scripts across repeated rounds with varying bracket tokens
    const(char)*[2] scripts = [CORPUS_SCRIPT_1, CORPUS_SCRIPT_2];
    for (int round = 0; round < 16; round++) {
        const(char)* s = scripts[round & 1];
        lexLua54(&gLex, s, cstrlen(s));
        int errs = parseLua54(&gLex, &gArena);
        if (gLex.lexErrors != 0 || errs != 0 || gArena.scopeViolations != 0) {
            return 0xDEAD0100UL + cast(ulong)round;
        }
        digest = mix64(digest, hashArena(&gArena));
        digest = mix64(digest, (cast(ulong)gLex.count << 32) ^ (cast(ulong)gLex.longStrings << 16) ^ cast(ulong)gLex.shortStrings);
    }

    return digest;
}
