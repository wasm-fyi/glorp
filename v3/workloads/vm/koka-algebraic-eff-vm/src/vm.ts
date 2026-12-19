import {
  CodeChunk,
  EFF_CHOICE,
  EFF_YIELD,
  OP_ADD,
  OP_CONST,
  OP_DIV,
  OP_DUP,
  OP_EQ,
  OP_HALT,
  OP_JMP,
  OP_JZ,
  OP_LOAD,
  OP_LT,
  OP_MOD,
  OP_MUL,
  OP_PERFORM,
  OP_POP,
  OP_POP_HANDLER,
  OP_PUSH_HANDLER,
  OP_STORE,
  OP_SUB,
  OP_XOR,
} from "./bytecode";
import {
  effContCapture,
  effContClone,
  effContGet,
  effContRestoreEv,
  effEvPop,
  effEvPush,
  effEvPerform,
} from "./gc_bridge";

const STACK_CAP: i32 = 256;
const LOCALS_CAP: i32 = 16;
const HANDLER_CAP: i32 = 32;
const QUEUE_CAP: i32 = 128;

class HandlerFrame {
  effTag: i32 = 0;
  markerId: i32 = 0;
  catchPc: i32 = 0;
  savedSp: i32 = 0;
}

class BranchTask {
  cid: i32 = 0;
  resumeVal: i32 = 0;
  localsSnap: StaticArray<i32> = new StaticArray<i32>(LOCALS_CAP);
}

export class EffectVM {
  stack: StaticArray<i32> = new StaticArray<i32>(STACK_CAP);
  locals: StaticArray<i32> = new StaticArray<i32>(LOCALS_CAP);
  handlers: StaticArray<HandlerFrame> = new StaticArray<HandlerFrame>(HANDLER_CAP);
  branchQueue: StaticArray<BranchTask> = new StaticArray<BranchTask>(QUEUE_CAP);

  sp: i32 = 0;
  hp: i32 = 0;
  nextMarker: i32 = 1;
  qHead: i32 = 0;
  qTail: i32 = 0;
  opsRun: i32 = 0;

  constructor() {
    for (let i = 0; i < HANDLER_CAP; i++) {
      this.handlers[i] = new HandlerFrame();
    }
    for (let i = 0; i < QUEUE_CAP; i++) {
      this.branchQueue[i] = new BranchTask();
    }
  }

  reset(): void {
    this.sp = 0;
    this.hp = 0;
    this.nextMarker = 1;
    this.qHead = 0;
    this.qTail = 0;
    this.opsRun = 0;
    for (let i = 0; i < LOCALS_CAP; i++) {
      this.locals[i] = 0;
    }
  }

  @inline
  push(v: i32): void {
    this.stack[this.sp++] = v;
  }

  @inline
  pop(): i32 {
    return this.stack[--this.sp];
  }

  private enqueueBranch(cid: i32, resumeVal: i32): void {
    const slot = this.qTail % QUEUE_CAP;
    const task = this.branchQueue[slot];
    task.cid = cid;
    task.resumeVal = resumeVal;
    for (let i = 0; i < LOCALS_CAP; i++) {
      task.localsSnap[i] = this.locals[i];
    }
    this.qTail++;
  }

  private unwindToHandler(effTag: i32): i32 {
    for (let i = this.hp - 1; i >= 0; i--) {
      if (this.handlers[i].effTag == effTag) {
        while (this.hp > i + 1) {
          this.hp--;
          effEvPop();
        }
        const hf = this.handlers[i];
        this.hp = i;
        this.sp = hf.savedSp;
        effEvPop();
        return hf.catchPc;
      }
    }
    return -1;
  }

  run(chunk: CodeChunk): i32 {
    let pc: i32 = 0;
    let finalAcc: i32 = 0;
    let steps: i32 = 0;
    const MAX_STEPS: i32 = 20000;

    while (steps < MAX_STEPS && pc < chunk.len) {
      steps++;
      this.opsRun++;
      const op = chunk.op[pc];
      const a = chunk.a[pc];
      const b = chunk.b[pc];
      const c = chunk.c[pc];

      if (op == OP_CONST) {
        this.push(a);
        pc++;
      } else if (op == OP_LOAD) {
        this.push(this.locals[a]);
        pc++;
      } else if (op == OP_STORE) {
        this.locals[a] = this.pop();
        pc++;
      } else if (op == OP_ADD) {
        const rhs = this.pop();
        const lhs = this.pop();
        this.push(lhs + rhs);
        pc++;
      } else if (op == OP_SUB) {
        const rhs = this.pop();
        const lhs = this.pop();
        this.push(lhs - rhs);
        pc++;
      } else if (op == OP_MUL) {
        const rhs = this.pop();
        const lhs = this.pop();
        this.push(lhs * rhs);
        pc++;
      } else if (op == OP_DIV) {
        const rhs = this.pop();
        const lhs = this.pop();
        this.push(rhs != 0 ? lhs / rhs : 0);
        pc++;
      } else if (op == OP_MOD) {
        const rhs = this.pop();
        const lhs = this.pop();
        this.push(rhs != 0 ? lhs % rhs : 0);
        pc++;
      } else if (op == OP_XOR) {
        const rhs = this.pop();
        const lhs = this.pop();
        this.push(lhs ^ rhs);
        pc++;
      } else if (op == OP_EQ) {
        const rhs = this.pop();
        const lhs = this.pop();
        this.push(lhs == rhs ? 1 : 0);
        pc++;
      } else if (op == OP_LT) {
        const rhs = this.pop();
        const lhs = this.pop();
        this.push(lhs < rhs ? 1 : 0);
        pc++;
      } else if (op == OP_JMP) {
        pc = a;
      } else if (op == OP_JZ) {
        const cond = this.pop();
        pc = cond == 0 ? a : pc + 1;
      } else if (op == OP_POP) {
        this.pop();
        pc++;
      } else if (op == OP_DUP) {
        this.push(this.stack[this.sp - 1]);
        pc++;
      } else if (op == OP_PUSH_HANDLER) {
        const marker = this.nextMarker++;
        const hf = this.handlers[this.hp++];
        hf.effTag = a;
        hf.markerId = marker;
        hf.catchPc = c;
        hf.savedSp = this.sp;
        effEvPush(a, marker, 1, b);
        pc++;
      } else if (op == OP_POP_HANDLER) {
        if (this.hp > 0) {
          this.hp--;
          const st = effEvPop();
          this.push(st);
        } else {
          this.push(0);
        }
        pc++;
      } else if (op == OP_PERFORM) {
        const arg = this.pop();
        const packed: i64 = effEvPerform(a, b, arg);
        const status: i32 = <i32>(packed >> 32);
        const payload: i32 = <i32>(packed & 0xffffffff);

        if (status == 0) {
          // Tail-resumptive normal return
          this.push(payload);
          pc++;
        } else if (status == 1) {
          // $exn_abort caught: unwind handler stack to matching Abort prompt
          const abortVal = payload & 0xffffff;
          const nextPc = this.unwindToHandler(a);
          this.push(abortVal);
          pc = nextPc >= 0 ? nextPc : chunk.len - 1;
        } else if (status == 2) {
          // $exn_yield caught: capture WasmGC continuation!
          if (a == EFF_CHOICE) {
            // Multi-shot continuation clone: branch 0 runs now, branch 1 queued!
            const cid0 = effContCapture(
              pc + 1,
              this.sp,
              this.hp,
              0,
              this.locals[0],
              this.locals[1],
              this.locals[2],
              this.locals[3]
            );
            const cid1 = effContClone(cid0);
            this.enqueueBranch(cid1, 1);
            this.push(0);
            pc++;
          } else {
            // Yield coroutine: capture, transform yielded value, and resume!
            const cid = effContCapture(
              pc + 1,
              this.sp,
              this.hp,
              0,
              this.locals[0],
              this.locals[1],
              this.locals[2],
              this.locals[3]
            );
            const resumed = (payload * 3 + effContGet(cid, 0)) ^ 0x55;
            this.push(resumed);
            pc = effContRestoreEv(cid);
          }
        } else {
          // $exn_fail caught (status == 3): try next queued multi-shot branch!
          if (this.qHead < this.qTail) {
            const task = this.branchQueue[this.qHead % QUEUE_CAP];
            this.qHead++;
            pc = effContRestoreEv(task.cid);
            this.sp = effContGet(task.cid, 1);
            for (let i = 0; i < LOCALS_CAP; i++) {
              this.locals[i] = task.localsSnap[i];
            }
            this.locals[0] = effContGet(task.cid, 4);
            this.locals[1] = effContGet(task.cid, 5);
            this.locals[2] = effContGet(task.cid, 6);
            this.locals[3] = effContGet(task.cid, 7);
            this.push(task.resumeVal);
          } else {
            // All branches exhausted: unwind Choice handler
            const nextPc = this.unwindToHandler(EFF_CHOICE);
            this.push(0);
            pc = nextPc >= 0 ? nextPc : chunk.len - 1;
          }
        }
      } else if (op == OP_HALT) {
        const res = this.sp > 0 ? this.pop() : 0;
        finalAcc = ((finalAcc * 16777619) ^ res) >>> 0;
        if (this.qHead < this.qTail) {
          // Continue remaining multi-shot choice branches!
          const task = this.branchQueue[this.qHead % QUEUE_CAP];
          this.qHead++;
          pc = effContRestoreEv(task.cid);
          this.sp = effContGet(task.cid, 1);
          for (let i = 0; i < LOCALS_CAP; i++) {
            this.locals[i] = task.localsSnap[i];
          }
          this.locals[0] = effContGet(task.cid, 4);
          this.locals[1] = effContGet(task.cid, 5);
          this.locals[2] = effContGet(task.cid, 6);
          this.locals[3] = effContGet(task.cid, 7);
          this.push(task.resumeVal);
        } else {
          break;
        }
      } else {
        break;
      }
    }
    return finalAcc;
  }
}
