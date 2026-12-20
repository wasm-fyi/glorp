library BenchmarkApp;

{$mode objfpc}
{$B-}

var
  v_buckets: array[0..256] of LongInt;
  v_recent: array[0..90] of LongInt;

procedure v_index_change(v_value: LongInt; v_delta: LongInt); forward;
function v_select_rank(v_target: LongInt): LongInt; forward;
function v_benchmark: LongInt; cdecl; forward;

procedure v_index_change(v_value: LongInt; v_delta: LongInt);
var
  v_index: LongInt;
begin
  v_index := (v_value + 1);
  while (v_index < 257) do begin
    v_buckets[v_index] := (v_buckets[v_index] + v_delta);
    v_index := (v_index + (v_index and (-v_index)));
  end;
end;

function v_select_rank(v_target: LongInt): LongInt;
var
  v_total: LongInt;
  v_found: LongInt;
  v_step: LongInt;
  v_position: LongInt;
begin
  v_total := 0;
  v_found := 0;
  v_step := 128;
  while (v_step > 0) do begin
    v_position := (v_found + v_step);
    if ((v_position < 257) and ((v_total + v_buckets[v_position]) < v_target)) then begin
      v_found := v_position;
      v_total := (v_total + v_buckets[v_position]);
    end;
    v_step := (v_step div 2);
  end;
  Exit(v_found);
end;

function v_benchmark: LongInt; cdecl;
var
  v_digest: LongInt;
  v_route: LongInt;
  v_index: LongInt;
  v_delivery: LongInt;
  v_slot: LongInt;
  generated_0: LongInt;
  v_waiting: LongInt;
  v_percentile: LongInt;
  v_median: LongInt;
begin
  FillChar(v_buckets, SizeOf(v_buckets), 0);
  FillChar(v_recent, SizeOf(v_recent), 0);
  v_digest := 17;
  for v_route := 0 to (31 - 1) do begin
    for v_index := 0 to (257 - 1) do begin
      v_buckets[v_index] := 0;
    end;
    for v_delivery := 0 to (2700 - 1) do begin
      v_slot := (v_delivery mod 91);
      if (v_delivery >= 91) then begin
        v_index_change(v_recent[v_slot], (-1));
      end;
      if ((v_delivery mod 37) < 9) then begin
        generated_0 := 87;
      end else begin
        generated_0 := 0;
      end;
      v_waiting := (((((v_route * 7) + ((v_delivery div 19) * 13)) + (v_delivery * 31)) mod 83) + generated_0);
      v_recent[v_slot] := v_waiting;
      v_index_change(v_waiting, 1);
      if ((v_delivery >= (91 - 1)) and ((v_delivery mod 11) = 0)) then begin
        v_percentile := v_select_rank(82);
        v_median := v_select_rank(46);
        v_digest := ((((v_digest * 31) + (19 * v_percentile)) + (3 * v_median)) mod 16777213);
      end;
    end;
  end;
  Exit(v_digest);
end;

exports v_benchmark name 'benchmark';

begin
end.
