// Systemd OnCalendar & 5-field Cron parser compiling into WasmGC SchedulePredicate closures

@external("env", "gc_pred_reset")
export declare function gc_pred_reset(cap: i32): void;

@external("env", "gc_pred_begin_schedule")
export declare function gc_pred_begin_schedule(): i32;

@external("env", "gc_pred_add_range")
export declare function gc_pred_add_range(
  schedId: i32,
  fieldId: i32,
  lo: i32,
  hi: i32,
  step: i32
): void;

@external("env", "gc_pred_add_mask")
export declare function gc_pred_add_mask(
  schedId: i32,
  fieldId: i32,
  mask: u64
): void;

@external("env", "gc_pred_add_lastday")
export declare function gc_pred_add_lastday(schedId: i32, offset: i32): void;

@external("env", "gc_pred_eval_timestamp")
export declare function gc_pred_eval_timestamp(schedId: i32, ts: i64): i32;

export const FIELD_YEAR: i32 = 0;
export const FIELD_MONTH: i32 = 1;
export const FIELD_DAY: i32 = 2;
export const FIELD_WDAY: i32 = 3;
export const FIELD_HOUR: i32 = 4;
export const FIELD_MIN: i32 = 5;
export const FIELD_SEC: i32 = 6;

function parseNamedWeekday(tok: string): i32 {
  const s = tok.toLowerCase();
  if (s == "sun" || s == "sunday") return 0;
  if (s == "mon" || s == "monday") return 1;
  if (s == "tue" || s == "tuesday") return 2;
  if (s == "wed" || s == "wednesday") return 3;
  if (s == "thu" || s == "thursday") return 4;
  if (s == "fri" || s == "friday") return 5;
  if (s == "sat" || s == "saturday") return 6;
  return -1;
}

function parseNamedMonth(tok: string): i32 {
  const s = tok.toLowerCase();
  if (s == "jan") return 1;
  if (s == "feb") return 2;
  if (s == "mar") return 3;
  if (s == "apr") return 4;
  if (s == "may") return 5;
  if (s == "jun") return 6;
  if (s == "jul") return 7;
  if (s == "aug") return 8;
  if (s == "sep") return 9;
  if (s == "oct") return 10;
  if (s == "nov") return 11;
  if (s == "dec") return 12;
  return -1;
}

function parseAtomVal(tok: string, fieldId: i32): i32 {
  if (fieldId == FIELD_WDAY) {
    const w = parseNamedWeekday(tok);
    if (w >= 0) return w;
  } else if (fieldId == FIELD_MONTH) {
    const m = parseNamedMonth(tok);
    if (m >= 0) return m;
  }
  let v: i32 = 0;
  for (let i = 0; i < tok.length; i++) {
    const c = tok.charCodeAt(i);
    if (c < 48 || c > 57) return -1;
    v = v * 10 + (c - 48);
  }
  if (fieldId == FIELD_WDAY && v == 7) return 0; // Cron allows 7 as Sunday
  return v;
}

function compileFieldExpr(
  schedId: i32,
  fieldId: i32,
  expr: string,
  minBound: i32,
  maxBound: i32
): void {
  if (expr == "*") return;

  // Handle simple single range/step without commas directly via RangeEnv when step > 1 or year
  const parts = expr.split(",");
  if (parts.length == 1) {
    const part = parts[0];
    const slashIdx = part.indexOf("/");
    let base = part;
    let step: i32 = 1;
    if (slashIdx >= 0) {
      base = part.slice(0, slashIdx);
      step = parseAtomVal(part.slice(slashIdx + 1), -1);
      if (step <= 0) step = 1;
    }
    if (base == "*") {
      gc_pred_add_range(schedId, fieldId, minBound, maxBound, step);
      return;
    }
    const dotIdx = base.indexOf("..");
    const dashIdx = dotIdx >= 0 ? -1 : base.indexOf("-");
    if (dotIdx >= 0 || dashIdx >= 0) {
      const sepLen = dotIdx >= 0 ? 2 : 1;
      const sepIdx = dotIdx >= 0 ? dotIdx : dashIdx;
      const lo = parseAtomVal(base.slice(0, sepIdx), fieldId);
      const hi = parseAtomVal(base.slice(sepIdx + sepLen), fieldId);
      gc_pred_add_range(schedId, fieldId, lo, hi, step);
      return;
    }
    const single = parseAtomVal(base, fieldId);
    if (slashIdx >= 0) {
      gc_pred_add_range(schedId, fieldId, single, maxBound, step);
    } else {
      gc_pred_add_range(schedId, fieldId, single, single, 1);
    }
    return;
  }

  // Multi-item list -> pack into 64-bit bitmask closure (all fields except year are <= 59)
  let mask: u64 = 0;
  for (let p = 0; p < parts.length; p++) {
    const part = parts[p];
    const slashIdx = part.indexOf("/");
    let base = part;
    let step: i32 = 1;
    if (slashIdx >= 0) {
      base = part.slice(0, slashIdx);
      step = parseAtomVal(part.slice(slashIdx + 1), -1);
      if (step <= 0) step = 1;
    }
    let lo = minBound;
    let hi = maxBound;
    if (base != "*") {
      const dotIdx = base.indexOf("..");
      const dashIdx = dotIdx >= 0 ? -1 : base.indexOf("-");
      if (dotIdx >= 0 || dashIdx >= 0) {
        const sepLen = dotIdx >= 0 ? 2 : 1;
        const sepIdx = dotIdx >= 0 ? dotIdx : dashIdx;
        lo = parseAtomVal(base.slice(0, sepIdx), fieldId);
        hi = parseAtomVal(base.slice(sepIdx + sepLen), fieldId);
      } else {
        lo = parseAtomVal(base, fieldId);
        hi = slashIdx >= 0 ? maxBound : lo;
      }
    }
    for (let v = lo; v <= hi; v += step) {
      if (v >= 0 && v < 64) {
        mask |= (<u64>1) << (<u64>v);
      }
    }
  }
  gc_pred_add_mask(schedId, fieldId, mask);
}

function compileDateSpec(schedId: i32, dateSpec: string): void {
  // Handle systemd end-of-month '~' syntax: YYYY-MM~DD or *-*-..
  const tildeIdx = dateSpec.indexOf("~");
  if (tildeIdx >= 0) {
    const ym = dateSpec.slice(0, tildeIdx);
    const offStr = dateSpec.slice(tildeIdx + 1);
    const dashIdx = ym.indexOf("-");
    if (dashIdx >= 0) {
      compileFieldExpr(schedId, FIELD_YEAR, ym.slice(0, dashIdx), 1970, 2100);
      compileFieldExpr(schedId, FIELD_MONTH, ym.slice(dashIdx + 1), 1, 12);
    }
    const off = parseAtomVal(offStr, -1);
    gc_pred_add_lastday(schedId, off > 0 ? off : 1);
    return;
  }

  const segs = dateSpec.split("-");
  if (segs.length == 3) {
    compileFieldExpr(schedId, FIELD_YEAR, segs[0], 1970, 2100);
    compileFieldExpr(schedId, FIELD_MONTH, segs[1], 1, 12);
    compileFieldExpr(schedId, FIELD_DAY, segs[2], 1, 31);
  }
}

function compileTimeSpec(schedId: i32, timeSpec: string): void {
  const segs = timeSpec.split(":");
  if (segs.length >= 2) {
    compileFieldExpr(schedId, FIELD_HOUR, segs[0], 0, 23);
    compileFieldExpr(schedId, FIELD_MIN, segs[1], 0, 59);
    if (segs.length >= 3) {
      compileFieldExpr(schedId, FIELD_SEC, segs[2], 0, 59);
    } else {
      gc_pred_add_range(schedId, FIELD_SEC, 0, 0, 1);
    }
  }
}

function expandPreset(expr: string): string {
  const s = expr.trim().toLowerCase();
  if (s == "@yearly" || s == "@annually" || s == "yearly" || s == "annually") {
    return "*-01-01 00:00:00";
  }
  if (s == "@monthly" || s == "monthly") return "*-*-01 00:00:00";
  if (s == "@weekly" || s == "weekly") return "Mon *-*-* 00:00:00";
  if (s == "@daily" || s == "@midnight" || s == "daily") return "*-*-* 00:00:00";
  if (s == "@hourly" || s == "hourly") return "*-*-* *:00:00";
  if (s == "minutely") return "*-*-* *:*:00";
  if (s == "quarterly") return "*-01,04,07,10-01 00:00:00";
  if (s == "semiannually") return "*-01,07-01 00:00:00";
  return "";
}

export function compileSchedule(rawExpr: string): i32 {
  const schedId = gc_pred_begin_schedule();
  const preset = expandPreset(rawExpr);
  const expr = preset.length > 0 ? preset : rawExpr.trim();

  // Split whitespace cleanly
  const rawTokens = expr.split(" ");
  const tokens = new Array<string>();
  for (let i = 0; i < rawTokens.length; i++) {
    const t = rawTokens[i].trim();
    if (t.length > 0) tokens.push(t);
  }

  // Standard 5-field Cron: min hour dom mon dow
  if (tokens.length == 5) {
    compileFieldExpr(schedId, FIELD_MIN, tokens[0], 0, 59);
    compileFieldExpr(schedId, FIELD_HOUR, tokens[1], 0, 23);
    compileFieldExpr(schedId, FIELD_DAY, tokens[2], 1, 31);
    compileFieldExpr(schedId, FIELD_MONTH, tokens[3], 1, 12);
    compileFieldExpr(schedId, FIELD_WDAY, tokens[4], 0, 6);
    gc_pred_add_range(schedId, FIELD_SEC, 0, 0, 1);
    return schedId;
  }

  // Systemd OnCalendar: [DayOfWeek] [Date] [Time]
  for (let i = 0; i < tokens.length; i++) {
    const tok = tokens[i];
    if (tok.indexOf(":") >= 0) {
      compileTimeSpec(schedId, tok);
    } else if (tok.indexOf("-") >= 0 || tok.indexOf("~") >= 0) {
      compileDateSpec(schedId, tok);
    } else {
      compileFieldExpr(schedId, FIELD_WDAY, tok, 0, 6);
    }
  }
  return schedId;
}
