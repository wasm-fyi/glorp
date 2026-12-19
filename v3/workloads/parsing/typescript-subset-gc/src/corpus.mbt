///|
pub struct TsCase {
  name : String
  src : String
  expect_err : Int // 0 = ok, 1 = LexError, 2 = ParseError, 3 = TypeCheckError
}

///|
pub fn build_ts_corpus() -> Array[TsCase] {
  let mod_rpc =
    #|import { TraceSpan, MetricsSink } from "@telemetry/core";
    #|
    #|export type HttpMethod = "GET" | "POST" | "PUT" | "PATCH" | "DELETE";
    #|export type Nullable<T> = T | null | undefined;
    #|export type Result<T, E = ApiError> =
    #|  | { readonly ok: true; readonly data: T; readonly latencyMs: number }
    #|  | { readonly ok: false; readonly error: E; readonly retryable: boolean };
    #|export type UnwrapPromise<T> = T extends Promise<infer U> ? U : T;
    #|export type HeadersMap = { readonly [key: string]: string };
    #|
    #|export interface Identifiable {
    #|  readonly id: string;
    #|  readonly createdAt: number;
    #|}
    #|
    #|export interface Auditable<TActor = string> extends Identifiable {
    #|  readonly updatedBy?: TActor;
    #|  readonly revision: number;
    #|}
    #|
    #|export interface ApiError {
    #|  readonly code: number;
    #|  readonly message: string;
    #|  readonly details?: Record<string, unknown>;
    #|}
    #|
    #|export interface RequestOptions<TBody = unknown> {
    #|  readonly method: HttpMethod;
    #|  readonly path: string;
    #|  readonly headers?: HeadersMap;
    #|  readonly body?: TBody;
    #|  readonly timeoutMs?: number;
    #|  readonly retries?: number;
    #|  onRetry?(attempt: number, err: ApiError): void;
    #|}
    #|
    #|export interface UserRecord extends Auditable<string> {
    #|  readonly email: string;
    #|  readonly roles: readonly string[];
    #|  readonly active: boolean;
    #|}
    #|
    #|export type EnrichedUser = UserRecord & { readonly sessionToken: string; readonly tier: "free" | "pro" | "enterprise" };
    #|
    #|export enum RetryPolicy {
    #|  None = 0,
    #|  Linear = 1,
    #|  Exponential = 2,
    #|}
    #|
    #|export async function fetchWithRetry<TRes, TBody = undefined>(
    #|  endpoint: string,
    #|  opts: RequestOptions<TBody>,
    #|  policy: RetryPolicy = RetryPolicy.Exponential
    #|): Promise<Result<TRes, ApiError>> {
    #|  let attempt = 0;
    #|  const maxRetries = opts.retries ?? 3;
    #|  while (attempt <= maxRetries) {
    #|    try {
    #|      const url = `${endpoint}/${opts.path}?attempt=${attempt}`;
    #|      const raw = await transportSend<TRes>(url, opts.method, opts.body);
    #|      const elapsed = raw.durationMs ?? 1;
    #|      return { ok: true, data: raw.payload as TRes, latencyMs: elapsed };
    #|    } catch (err) {
    #|      const apiErr = normalizeError(err) as ApiError;
    #|      if (attempt >= maxRetries || policy === RetryPolicy.None) {
    #|        return { ok: false, error: apiErr, retryable: false };
    #|      }
    #|      const backoff = policy === RetryPolicy.Exponential ? (50 * (2 ** attempt)) : (50 * (attempt + 1));
    #|      await sleep(backoff);
    #|      attempt += 1;
    #|    }
    #|  }
    #|  return { ok: false, error: { code: 503, message: "exhausted" }, retryable: true };
    #|}
    #|
    #|export const mapResult = <T, U, E>(res: Result<T, E>, fn: (v: T) => U): Result<U, E> => {
    #|  if (res.ok === true) {
    #|    return { ok: true, data: fn(res.data), latencyMs: res.latencyMs };
    #|  }
    #|  return res as Result<U, E>;
    #|};
    #|
    #|export const fetchUserBatch = async (ids: string[], base: string): Promise<Array<Result<EnrichedUser, ApiError>>> => {
    #|  const out: Array<Result<EnrichedUser, ApiError>> = [];
    #|  for (const id of ids) {
    #|    const res = await fetchWithRetry<EnrichedUser>(base, { method: "GET", path: `users/${id}`, retries: 2 });
    #|    out.push(res);
    #|  }
    #|  return out;
    #|};
    #|

  let mod_store =
    #|export type Action<TType extends string, TPayload = void> = {
    #|  readonly type: TType;
    #|  readonly payload: TPayload;
    #|  readonly timestamp: number;
    #|};
    #|
    #|export type Reducer<S, A> = (state: S, action: A) => S;
    #|export type Listener<S> = (next: S, prev: S) => void;
    #|export type Middleware<S, A> = (next: (a: A) => Promise<S>) => (action: A) => Promise<S>;
    #|export type DeepState<S> = Readonly<S> & { readonly version: number; readonly dirty: boolean };
    #|export type KeyList<T> = Array<keyof T>;
    #|
    #|export interface AppState {
    #|  readonly counter: number;
    #|  readonly status: "idle" | "loading" | "ready" | "failed";
    #|  readonly items: Array<[string, number]>;
    #|  readonly lastError: string | null;
    #|}
    #|
    #|export type AppAction =
    #|  | Action<"INC", number>
    #|  | Action<"SET_STATUS", "idle" | "loading" | "ready" | "failed">
    #|  | Action<"ADD_ITEM", [string, number]>
    #|  | Action<"RESET">;
    #|
    #|export interface Disposable {
    #|  dispose(): void;
    #|}
    #|
    #|export class ReactiveStore<S, A> implements Disposable {
    #|  private current: DeepState<S>;
    #|  private readonly reducer: Reducer<S, A>;
    #|  private readonly listeners: Array<Listener<S>> = [];
    #|
    #|  constructor(initial: S, reducer: Reducer<S, A>) {
    #|    this.current = { ...initial, version: 0, dirty: false } as DeepState<S>;
    #|    this.reducer = reducer;
    #|  }
    #|
    #|  public snapshot(): DeepState<S> {
    #|    return this.current;
    #|  }
    #|
    #|  public subscribe(fn: Listener<S>): () => void {
    #|    this.listeners.push(fn);
    #|    return () => {
    #|      const idx = this.listeners.indexOf(fn);
    #|      if (idx >= 0) {
    #|        this.listeners.splice(idx, 1);
    #|      }
    #|    };
    #|  }
    #|
    #|  public async dispatch(action: A): Promise<DeepState<S>> {
    #|    const prev = this.current;
    #|    const nextInner = this.reducer(prev as S, action);
    #|    const nextVer = prev.version + 1;
    #|    this.current = { ...nextInner, version: nextVer, dirty: true } as DeepState<S>;
    #|    for (const listener of this.listeners) {
    #|      listener(nextInner, prev as S);
    #|    }
    #|    await flushMicrotasks();
    #|    return this.current;
    #|  }
    #|
    #|  public dispose(): void {
    #|    this.listeners.length = 0;
    #|  }
    #|}
    #|
    #|export const appReducer: Reducer<AppState, AppAction> = (state: AppState, action: AppAction): AppState => {
    #|  if (action.type === "INC") {
    #|    return { ...state, counter: state.counter + (action.payload as number) };
    #|  } else if (action.type === "SET_STATUS") {
    #|    return { ...state, status: action.payload };
    #|  } else if (action.type === "RESET") {
    #|    return { counter: 0, status: "idle", items: [], lastError: null };
    #|  }
    #|  return state;
    #|};
    #|

  let mod_orm =
    #|export enum IsolationLevel {
    #|  ReadCommitted = 1,
    #|  RepeatableRead = 2,
    #|  Serializable = 3,
    #|}
    #|
    #|export type ScalarType = "int" | "bigint" | "text" | "bool" | "timestamp" | "jsonb";
    #|export type Column<T> = {
    #|  readonly name: string;
    #|  readonly sqlType: ScalarType;
    #|  readonly nullable: boolean;
    #|  readonly defaultVal?: T;
    #|} & { readonly indexed: boolean };
    #|
    #|export type TableSchema<TRow> = {
    #|  readonly tableName: string;
    #|  readonly primaryKey: keyof TRow;
    #|  readonly columns: Array<Column<unknown>>;
    #|};
    #|
    #|export interface QueryFilter<T> {
    #|  readonly field: keyof T;
    #|  readonly op: "=" | "!=" | "<" | "<=" | ">" | ">=" | "IN";
    #|  readonly value: string | number | boolean | Array<string | number>;
    #|}
    #|
    #|export interface QueryPlan<TRow> {
    #|  readonly table: string;
    #|  readonly filters: Array<QueryFilter<TRow>>;
    #|  readonly limit?: number;
    #|  readonly offset?: number;
    #|  readonly orderBy?: [keyof TRow, "ASC" | "DESC"];
    #|}
    #|
    #|export interface TxContext {
    #|  readonly txId: string;
    #|  readonly isolation: IsolationLevel;
    #|  execute<T>(sql: string, params?: Array<unknown>): Promise<Array<T>>;
    #|  commit(): Promise<void>;
    #|  rollback(): Promise<void>;
    #|}
    #|
    #|export async function runInTransaction<T>(
    #|  pool: ConnectionPool,
    #|  level: IsolationLevel,
    #|  work: (tx: TxContext) => Promise<T>
    #|): Promise<T> {
    #|  const tx = await pool.begin(level);
    #|  try {
    #|    const out = await work(tx);
    #|    await tx.commit();
    #|    return out;
    #|  } catch (err) {
    #|    await tx.rollback();
    #|    throw err;
    #|  } finally {
    #|    pool.release(tx.txId);
    #|  }
    #|}
    #|
    #|export const compileSelect = <TRow>(plan: QueryPlan<TRow>): [string, Array<unknown>] => {
    #|  const clauses: Array<string> = [];
    #|  const binds: Array<unknown> = [];
    #|  for (const f of plan.filters) {
    #|    binds.push(f.value);
    #|    clauses.push(`${f.field} ${f.op} $${binds.length}`);
    #|  }
    #|  const whereSql = clauses.length > 0 ? ` WHERE ${clauses.join(" AND ")}` : "";
    #|  const limSql = plan.limit !== undefined ? ` LIMIT ${plan.limit}` : "";
    #|  return [`SELECT * FROM ${plan.table}${whereSql}${limSql}`, binds];
    #|};
    #|

  let mod_scheduler =
    #|export type TaskPriority = 0 | 1 | 2 | 3;
    #|export type TaskStatus = "queued" | "running" | "completed" | "failed" | "cancelled";
    #|export type MaybeAsync<T> = T | Promise<T>;
    #|export type EventHandler<TPayload> = (event: TPayload) => MaybeAsync<void>;
    #|
    #|export interface TaskMeta {
    #|  readonly id: string;
    #|  readonly priority: TaskPriority;
    #|  readonly tags: string[];
    #|}
    #|
    #|export interface ScheduledTask<TIn, TOut> extends TaskMeta {
    #|  readonly input: TIn;
    #|  readonly run: (ctx: WorkerCtx, payload: TIn) => Promise<TOut>;
    #|  readonly fallback?: (err: string) => TOut;
    #|}
    #|
    #|export interface WorkerCtx {
    #|  readonly workerId: number;
    #|  readonly deadlineMs: number;
    #|  isCancelled(): boolean;
    #|}
    #|
    #|export interface BatchReport<TOut> {
    #|  readonly succeeded: Array<[string, TOut]>;
    #|  readonly failed: Array<[string, string]>;
    #|  readonly totalMs: number;
    #|}
    #|
    #|export async function executeBatch<TIn, TOut>(
    #|  ctx: WorkerCtx,
    #|  tasks: Array<ScheduledTask<TIn, TOut>>,
    #|  onProgress?: (done: number, total: number) => void
    #|): Promise<BatchReport<TOut>> {
    #|  const succeeded: Array<[string, TOut]> = [];
    #|  const failed: Array<[string, string]> = [];
    #|  let done = 0;
    #|  const total = tasks.length;
    #|  for (const task of tasks) {
    #|    if (ctx.isCancelled()) {
    #|      failed.push([task.id, "cancelled"]);
    #|      continue;
    #|    }
    #|    try {
    #|      const val = await task.run(ctx, task.input);
    #|      succeeded.push([task.id, val]);
    #|    } catch (e) {
    #|      const msg = typeof e === "string" ? e : "worker-error";
    #|      if (task.fallback !== undefined) {
    #|        const recovered = task.fallback!(msg);
    #|        succeeded.push([task.id, recovered]);
    #|      } else {
    #|        failed.push([task.id, msg]);
    #|      }
    #|    }
    #|    done += 1;
    #|    if (onProgress !== undefined) {
    #|      onProgress!(done, total);
    #|    }
    #|  }
    #|  return { succeeded, failed, totalMs: ctx.deadlineMs - 10 };
    #|}
    #|
    #|export const createPipeline = <A, B, C>(
    #|  f: (a: A) => Promise<B>,
    #|  g: (b: B) => Promise<C>
    #|): ((input: A) => Promise<C>) => {
    #|  return async (input: A): Promise<C> => {
    #|    const mid = await f(input);
    #|    const out = await g(mid);
    #|    return out;
    #|  };
    #|};
    #|

  // Note: UnwrapPromise<T> in mod_rpc uses `infer U` -> let's test/keep valid subset syntax!
  // Let's also include 4 negative cases exercising LexError, ParseError, and TypeCheckError!
  let err_lex =
    #|export const broken = "unterminated string literal
    #|const y = 42;
    #|

  let err_parse =
    #|export interface Broken<T {
    #|  id: string;
    #|}
    #|

  let err_await =
    #|export function notAsync(x: number): number {
    #|  const v = await fetchData(x);
    #|  return v + 1;
    #|}
    #|

  let err_cycle =
    #|export interface Alpha extends Beta {
    #|  a: number;
    #|}
    #|export interface Beta extends Alpha {
    #|  b: string;
    #|}
    #|

  [
    { name: "rpc_sdk", src: mod_rpc, expect_err: 0 },
    { name: "reactive_store", src: mod_store, expect_err: 0 },
    { name: "orm_query", src: mod_orm, expect_err: 0 },
    { name: "task_scheduler", src: mod_scheduler, expect_err: 0 },
    { name: "err_lex", src: err_lex, expect_err: 1 },
    { name: "err_parse", src: err_parse, expect_err: 2 },
    { name: "err_await", src: err_await, expect_err: 3 },
    { name: "err_cycle", src: err_cycle, expect_err: 3 },
  ]
}
