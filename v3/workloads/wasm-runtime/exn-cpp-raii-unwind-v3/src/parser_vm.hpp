#ifndef EXN_PARSER_VM_HPP
#define EXN_PARSER_VM_HPP

#include "tx_store.hpp"

struct VmException {
  uint32_t code;
  uint32_t pos;
  UnwindTelemetry *telem;

  VmException(uint32_t c, uint32_t p, UnwindTelemetry *t);
  VmException(const VmException &o);
  ~VmException();
};

struct ParseError : VmException {
  uint8_t ch;
  ParseError(uint32_t p, uint8_t c, UnwindTelemetry *t)
      : VmException(100u, p, t), ch(c) {}
};

struct EvalError : VmException {
  int64_t operand;
  EvalError(uint32_t c, uint32_t p, int64_t op, UnwindTelemetry *t)
      : VmException(c, p, t), operand(op) {}
};

struct DivZeroError : EvalError {
  DivZeroError(uint32_t p, int64_t op, UnwindTelemetry *t)
      : EvalError(201u, p, op, t) {}
};

struct OverflowError : EvalError {
  OverflowError(uint32_t p, int64_t op, UnwindTelemetry *t)
      : EvalError(202u, p, op, t) {}
};

struct KeyMissingError : EvalError {
  uint32_t key;
  KeyMissingError(uint32_t p, uint32_t k, UnwindTelemetry *t)
      : EvalError(203u, p, static_cast<int64_t>(k), t), key(k) {}
};

struct TxAbortError : VmException {
  uint32_t tx_level;
  bool recoverable;
  TxAbortError(uint32_t p, uint32_t lvl, bool rec, UnwindTelemetry *t)
      : VmException(301u, p, t), tx_level(lvl), recoverable(rec) {}
};

struct UnrelatedTrap {
  uint64_t payload;
};

int64_t eval_script_program(const char *src, TxKvStore &store, UnwindTelemetry &telem);
int64_t run_recursive_unwind_tower(int32_t depth, int32_t trigger_at, TxKvStore &store,
                                   UnwindTelemetry &telem);

#endif
