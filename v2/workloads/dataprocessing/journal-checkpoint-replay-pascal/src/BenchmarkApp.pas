library BenchmarkApp;

{$mode objfpc}
{$B-}

var
  v_keys: array[0..2111] of LongInt;
  v_changes: array[0..2111] of LongInt;
  v_balances: array[0..63] of LongInt;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest: LongInt;
  v_ledger: LongInt;
  v_key: LongInt;
  v_event: LongInt;
  v_applied: LongInt;
  v_query: LongInt;
  v_checkpoint: LongInt;
  v_i: LongInt;
begin
  FillChar(v_keys, SizeOf(v_keys), 0);
  FillChar(v_changes, SizeOf(v_changes), 0);
  FillChar(v_balances, SizeOf(v_balances), 0);
  v_digest := 17;
  for v_ledger := 0 to (41 - 1) do begin
    for v_key := 0 to (64 - 1) do begin
      v_balances[v_key] := 0;
    end;
    for v_event := 0 to (2112 - 1) do begin
      v_keys[v_event] := ((((v_event * 13) + ((v_event div 21) * 17)) + (v_ledger * 19)) mod 64);
      v_changes[v_event] := (((((v_event * 41) + ((v_event div 19) * 7)) + (v_ledger * 13)) mod 79) - 37);
    end;
    v_applied := 0;
    for v_query := 0 to (132 - 1) do begin
      v_checkpoint := ((((v_query * 79) + ((v_query div 17) * 53)) + (v_ledger * 23)) mod 2112);
      while (v_applied < v_checkpoint) do begin
        v_balances[v_keys[v_applied]] := (v_balances[v_keys[v_applied]] + v_changes[v_applied]);
        Inc(v_applied);
      end;
      while (v_applied > v_checkpoint) do begin
        Dec(v_applied);
        v_balances[v_keys[v_applied]] := (v_balances[v_keys[v_applied]] - v_changes[v_applied]);
      end;
      for v_i := 0 to (8 - 1) do begin
        v_key := ((((v_query * 3) + (v_i * 13)) + (v_ledger * 7)) mod 64);
        v_digest := (((((v_digest * 31) + (11 * v_key)) + v_balances[v_key]) + 50000) mod 16777213);
      end;
    end;
  end;
  Exit(v_digest);
end;

exports v_benchmark name 'benchmark';

begin
end.
