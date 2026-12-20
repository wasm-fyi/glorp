library BenchmarkApp;

{$mode objfpc}
{$B-}

var
  v_head: array[0..95] of LongInt;
  v_next: array[0..1055] of LongInt;
  v_begin: array[0..1055] of LongInt;
  v_end: array[0..1055] of LongInt;
  v_stamp: array[0..1055] of LongInt;
  v_balance: array[0..1055] of LongInt;

function v_versionAt(v_key: LongInt; v_effectiveDate: LongInt; v_revision: LongInt): LongInt; forward;
function v_benchmark: LongInt; cdecl; forward;

function v_versionAt(v_key: LongInt; v_effectiveDate: LongInt; v_revision: LongInt): LongInt;
var
  v_latest: LongInt;
  v_version: LongInt;
begin
  v_latest := (-1);
  v_version := v_head[v_key];
  while (v_version >= 0) do begin
    if (((v_stamp[v_version] <= v_revision) and (v_begin[v_version] <= v_effectiveDate)) and (v_effectiveDate < v_end[v_version])) then begin
      if (((v_latest < 0) or (v_stamp[v_version] > v_stamp[v_latest])) or ((v_stamp[v_version] = v_stamp[v_latest]) and (v_version > v_latest))) then begin
        v_latest := v_version;
      end;
    end;
    v_version := v_next[v_version];
  end;
  Exit(v_latest);
end;

function v_benchmark: LongInt; cdecl;
var
  v_digest: LongInt;
  v_ledger: LongInt;
  v_key: LongInt;
  v_i: LongInt;
  v_q: LongInt;
  v_effectiveDate: LongInt;
  v_revision: LongInt;
  v_portfolio: LongInt;
  v_total: LongInt;
  v_rows: LongInt;
  v_account: LongInt;
  v_version: LongInt;
begin
  FillChar(v_head, SizeOf(v_head), 0);
  FillChar(v_next, SizeOf(v_next), 0);
  FillChar(v_begin, SizeOf(v_begin), 0);
  FillChar(v_end, SizeOf(v_end), 0);
  FillChar(v_stamp, SizeOf(v_stamp), 0);
  FillChar(v_balance, SizeOf(v_balance), 0);
  v_digest := 17;
  for v_ledger := 0 to (41 - 1) do begin
    for v_key := 0 to (96 - 1) do begin
      v_head[v_key] := (-1);
    end;
    for v_i := 0 to (1056 - 1) do begin
      v_key := (((v_i * 13) + (v_ledger * 31)) mod 96);
      v_next[v_i] := v_head[v_key];
      v_head[v_key] := v_i;
      v_begin[v_i] := (((((v_i div 96) * 31) + ((v_i mod 29) * 11)) + (v_ledger * 13)) mod 733);
      v_end[v_i] := ((v_begin[v_i] + 20) + (((v_i * 53) + (v_ledger * 19)) mod 247));
      v_stamp[v_i] := (((((v_i div 17) * 7) + (v_ledger * 43)) + ((v_i mod 31) * 13)) mod 721);
      v_balance[v_i] := ((((v_i * 331) + (v_ledger * 131)) mod 16303) - 7900);
    end;
    for v_q := 0 to (913 - 1) do begin
      v_effectiveDate := ((((v_q * 37) + (v_ledger * 19)) + ((v_q div 19) * 3)) mod 913);
      v_revision := (((v_q * 61) + (v_ledger * 131)) mod 721);
      v_portfolio := (((v_q * 23) + (v_ledger * 11)) mod 12);
      v_total := 0;
      v_rows := 0;
      v_account := v_portfolio;
      while v_account < 96 do begin
        v_version := v_versionAt(v_account, v_effectiveDate, v_revision);
        if (v_version >= 0) then begin
          v_total := (v_total + v_balance[v_version]);
          Inc(v_rows);
        end;
        Inc(v_account, 12);
      end;
      v_digest := ((((((v_digest * 31) + v_total) + 64000) + (131 * v_rows)) + v_effectiveDate) mod 16777213);
    end;
  end;
  Exit(v_digest);
end;

exports v_benchmark name 'benchmark';

begin
end.
