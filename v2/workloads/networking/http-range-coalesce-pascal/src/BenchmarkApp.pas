library BenchmarkApp;

{$mode objfpc}
{$B-}

var
  v_begin_at: array[0..36] of LongInt;
  v_end_at: array[0..36] of LongInt;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest: LongInt;
  v_request: LongInt;
  v_size: LongInt;
  v_valid: LongInt;
  v_range_index: LongInt;
  v_span: LongInt;
  v_start: LongInt;
  v_finish: LongInt;
  v_slot: LongInt;
  v_index: LongInt;
  v_from: LongInt;
  v_to: LongInt;
begin
  FillChar(v_begin_at, SizeOf(v_begin_at), 0);
  FillChar(v_end_at, SizeOf(v_end_at), 0);
  v_digest := 17;
  for v_request := 0 to (551 - 1) do begin
    v_size := (1700 + (((v_request * 31) + ((v_request div 17) * 41)) mod 9711));
    v_valid := 0;
    for v_range_index := 0 to (37 - 1) do begin
      v_span := (17 + (((v_range_index * 43) + (v_request * 7)) mod 510));
      v_start := (((v_range_index * 187) + (v_request * 301)) mod (v_size + 870));
      v_finish := (v_start + v_span);
      if (((v_range_index + v_request) mod 13) = 1) then begin
        v_start := (v_size - v_span);
        v_finish := v_size;
      end else begin
        if (((v_range_index - v_request) mod 11) = 0) then begin
          v_finish := v_size;
        end;
      end;
      if (v_start >= v_size) then begin
        Continue;
      end;
      if (v_start < 0) then begin
        v_start := 0;
      end;
      if (v_finish > v_size) then begin
        v_finish := v_size;
      end;
      v_slot := v_valid;
      while ((v_slot > 0) and (v_begin_at[(v_slot - 1)] > v_start)) do begin
        v_begin_at[v_slot] := v_begin_at[(v_slot - 1)];
        v_end_at[v_slot] := v_end_at[(v_slot - 1)];
        Dec(v_slot);
      end;
      v_begin_at[v_slot] := v_start;
      v_end_at[v_slot] := v_finish;
      Inc(v_valid);
    end;
    v_index := 0;
    while (v_index < v_valid) do begin
      v_from := v_begin_at[v_index];
      v_to := v_end_at[v_index];
      Inc(v_index);
      while ((v_index < v_valid) and (v_begin_at[v_index] <= v_to)) do begin
        if (v_end_at[v_index] > v_to) then begin
          v_to := v_end_at[v_index];
        end;
        Inc(v_index);
      end;
      v_digest := ((((v_digest * 31) + (3 * v_from)) + (7 * (v_to - v_from))) mod 16777213);
    end;
    v_digest := ((((v_digest * 31) + v_size) + v_valid) mod 16777213);
  end;
  Exit(v_digest);
end;

exports v_benchmark name 'benchmark';

begin
end.
