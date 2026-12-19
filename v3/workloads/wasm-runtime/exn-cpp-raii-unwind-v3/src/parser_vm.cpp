#include "parser_vm.hpp"
#include "glorp_shim.h"

VmException::VmException(uint32_t c, uint32_t p, UnwindTelemetry *t)
    : code(c), pos(p), telem(t) {}

VmException::VmException(const VmException &o)
    : code(o.code), pos(o.pos), telem(o.telem) {}

VmException::~VmException() {
  if (telem) {
    telem->exn_destroyed++;
    telem->trace_hash = glorp_fnv1a64_u64(telem->trace_hash, 0x700000ULL | code);
  }
}

namespace {

struct ExprParser {
  const char *src;
  uint32_t pos;
  TxKvStore *store;
  UnwindTelemetry *telem;
  int32_t depth;

  void skip_ws() {
    while (src[pos] == ' ' || src[pos] == '\t' || src[pos] == '\n') pos++;
  }

  char peek() {
    skip_ws();
    return src[pos];
  }

  __attribute__((noinline)) int64_t parse_expr() {
    UnwindTraceGuard g(telem, 0x10u + static_cast<uint32_t>(depth & 15), &depth);
    if (depth > 28) {
      throw OverflowError(pos, depth, telem);
    }
    int64_t lhs = parse_term();
    while (true) {
      char c = peek();
      if (c == '+' || c == '-') {
        pos++;
        int64_t rhs = parse_term();
        if (c == '+') lhs += rhs;
        else lhs -= rhs;
      } else {
        break;
      }
    }
    return lhs;
  }

  __attribute__((noinline)) int64_t parse_term() {
    UnwindTraceGuard g(telem, 0x20u + static_cast<uint32_t>(depth & 15), &depth);
    int64_t lhs = parse_factor();
    while (true) {
      char c = peek();
      if (c == '*' || c == '/' || c == '%') {
        pos++;
        int64_t rhs = parse_factor();
        if (c == '*') {
          lhs *= rhs;
        } else {
          if (rhs == 0) throw DivZeroError(pos, lhs, telem);
          lhs = (c == '/') ? (lhs / rhs) : (lhs % rhs);
        }
      } else {
        break;
      }
    }
    return lhs;
  }

  __attribute__((noinline)) int64_t parse_factor() {
    UnwindTraceGuard g(telem, 0x30u + static_cast<uint32_t>(depth & 15), &depth);
    char c = peek();
    if (c == '(') {
      pos++;
      int64_t v = parse_expr();
      if (peek() != ')') throw ParseError(pos, static_cast<uint8_t>(peek()), telem);
      pos++;
      return v;
    }
    if (c == '-') {
      pos++;
      return -parse_factor();
    }
    if (c == '$') {
      pos++;
      uint32_t key = 0;
      if (src[pos] < '0' || src[pos] > '9') throw ParseError(pos, static_cast<uint8_t>(src[pos]), telem);
      while (src[pos] >= '0' && src[pos] <= '9') {
        key = key * 10u + static_cast<uint32_t>(src[pos++] - '0');
      }
      int64_t val = 0;
      if (!store->get(key, val)) throw KeyMissingError(pos, key, telem);
      return val;
    }
    if (c == '!') {
      pos++;
      throw TxAbortError(pos, static_cast<uint32_t>(depth), true, telem);
    }
    if (c == '?') {
      pos++;
      throw UnrelatedTrap{0xdeadbeef00000000ULL | pos};
    }
    if (c >= '0' && c <= '9') {
      int64_t v = 0;
      while (src[pos] >= '0' && src[pos] <= '9') {
        v = v * 10 + (src[pos++] - '0');
      }
      return v;
    }
    throw ParseError(pos, static_cast<uint8_t>(c), telem);
  }
};

__attribute__((noinline))
int64_t eval_tx_block(ExprParser &p, uint32_t key, const char *expr_text, uint32_t level) {
  JournalSavepoint sp(p.store, level);
  p.store->put(key, static_cast<int64_t>(level) * 100 + 7);
  ExprParser sub{expr_text, 0, p.store, p.telem, p.depth};
  int64_t val = 0;
  try {
    val = sub.parse_expr();
  } catch (const DivZeroError &dz) {
    p.telem->catches_hit++;
    if (dz.operand > 50) {
      p.telem->rethrows_hit++;
      throw;
    }
    val = 111;
  } catch (const KeyMissingError &km) {
    p.telem->catches_hit++;
    p.store->put(km.key, 17);
    ExprParser retry{expr_text, 0, p.store, p.telem, p.depth};
    val = retry.parse_expr();
  }
  p.store->put(key + 100u, val);
  sp.commit();
  return val;
}

} // namespace

int64_t eval_script_program(const char *src, TxKvStore &store, UnwindTelemetry &telem) {
  ExprParser root{src, 0, &store, &telem, 0};
  int64_t total = 0;

  // Split semicolon-separated statements and run each inside transactional multi-catch
  uint32_t start = 0;
  uint32_t stmt_id = 1;
  while (src[start] != '\0') {
    uint32_t end = start;
    while (src[end] != '\0' && src[end] != ';') end++;

    char buf[160];
    uint32_t len = end - start;
    if (len >= sizeof(buf)) len = sizeof(buf) - 1u;
    for (uint32_t i = 0; i < len; i++) buf[i] = src[start + i];
    buf[len] = '\0';

    try {
      JournalSavepoint outer_sp(&store, stmt_id * 10u);
      store.put(stmt_id, static_cast<int64_t>(stmt_id * 13u));
      int64_t v = eval_tx_block(root, stmt_id + 20u, buf, stmt_id);
      outer_sp.commit();
      total += v;
    } catch (const DivZeroError &dz) {
      telem.catches_hit++;
      total += static_cast<int64_t>(dz.code) + dz.operand;
    } catch (const EvalError &ev) {
      telem.catches_hit++;
      total += static_cast<int64_t>(ev.code) + ev.operand;
    } catch (const ParseError &pe) {
      telem.catches_hit++;
      total += static_cast<int64_t>(pe.code) + pe.ch;
    } catch (const TxAbortError &ta) {
      telem.catches_hit++;
      total -= static_cast<int64_t>(ta.tx_level * 17u);
    } catch (const VmException &ve) {
      telem.catches_hit++;
      total += static_cast<int64_t>(ve.code);
    } catch (...) {
      telem.catches_hit++;
      total += 9999;
    }

    if (src[end] == '\0') break;
    start = end + 1u;
    stmt_id++;
  }
  return total;
}

__attribute__((noinline))
static int64_t tower_step(int32_t cur, int32_t target, TxKvStore &store, UnwindTelemetry &telem) {
  UnwindTraceGuard frame_guard(&telem, static_cast<uint32_t>(cur), nullptr);
  JournalSavepoint sp(&store, static_cast<uint32_t>(cur + 500));
  store.put(static_cast<uint32_t>(400 + cur), cur * 31 + 5);

  if (cur == target) {
    if ((target & 3) == 0) {
      throw DivZeroError(static_cast<uint32_t>(cur), cur * 100, &telem);
    } else if ((target & 3) == 1) {
      throw TxAbortError(static_cast<uint32_t>(cur), static_cast<uint32_t>(cur), false, &telem);
    } else if ((target & 3) == 2) {
      throw UnrelatedTrap{static_cast<uint64_t>(cur) * 777ULL};
    } else {
      sp.commit();
      return cur * 19;
    }
  }

  try {
    int64_t sub = tower_step(cur + 1, target, store, telem);
    if ((cur & 1) == 0) sp.commit();
    return sub + cur;
  } catch (const EvalError &ev) {
    telem.catches_hit++;
    if (cur > 3) {
      telem.rethrows_hit++;
      throw; // unwind mid-tower levels via rethrow + RAII rollback
    }
    sp.commit();
    return ev.operand + cur;
  }
}

int64_t run_recursive_unwind_tower(int32_t depth, int32_t trigger_at, TxKvStore &store,
                                   UnwindTelemetry &telem) {
  int64_t acc = 0;
  for (int32_t d = 1; d <= depth; d++) {
    try {
      acc += tower_step(0, (d % (trigger_at + 1)) + 4, store, telem);
    } catch (const TxAbortError &ta) {
      telem.catches_hit++;
      acc += static_cast<int64_t>(ta.tx_level) * 11;
    } catch (const VmException &ve) {
      telem.catches_hit++;
      acc += static_cast<int64_t>(ve.code) * 3;
    } catch (...) {
      telem.catches_hit++;
      acc += 4321;
    }
  }
  return acc;
}
