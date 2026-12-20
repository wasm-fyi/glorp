library BenchmarkApp;

{$mode objfpc}
{$B-}

var
  v_previous: array[0..64] of LongInt;
  v_current: array[0..64] of LongInt;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_infinity: LongInt;
  v_digest: LongInt;
  v_sensor: LongInt;
  v_j: LongInt;
  v_i: LongInt;
  generated_0: LongInt;
  v_first: LongInt;
  generated_1: LongInt;
  v_last: LongInt;
  v_position_a: LongInt;
  v_a: LongInt;
  v_position_b: LongInt;
  v_b: LongInt;
  v_best: LongInt;
  v_cost: LongInt;
  generated_2: LongInt;
  v_difference: LongInt;
begin
  FillChar(v_previous, SizeOf(v_previous), 0);
  FillChar(v_current, SizeOf(v_current), 0);
  v_infinity := 1000000;
  v_digest := 17;
  for v_sensor := 0 to (91 - 1) do begin
    for v_j := 0 to (65 - 1) do begin
      v_previous[v_j] := v_infinity;
    end;
    v_previous[0] := 0;
    for v_i := 1 to (65 - 1) do begin
      for v_j := 0 to (65 - 1) do begin
        v_current[v_j] := v_infinity;
      end;
      if (v_i > 9) then begin
        generated_0 := (v_i - 9);
      end else begin
        generated_0 := 1;
      end;
      v_first := generated_0;
      if (v_i < 55) then begin
        generated_1 := (v_i + 9);
      end else begin
        generated_1 := 64;
      end;
      v_last := generated_1;
      v_position_a := (v_i + (v_sensor mod 7));
      v_a := ((((v_position_a * 13) + ((v_position_a div 9) * 17)) + (v_sensor * 31)) mod 97);
      for v_j := v_first to ((v_last + 1) - 1) do begin
        v_position_b := (v_j + ((v_sensor + (v_j div 13)) mod 7));
        v_b := ((((v_position_b * 13) + ((v_position_b div 9) * 17)) + (v_sensor * 31)) mod 97);
        v_best := v_previous[(v_j - 1)];
        v_cost := v_best;
        if ((v_previous[v_j] + 5) < v_cost) then begin
          v_cost := (v_previous[v_j] + 5);
        end;
        if ((v_current[(v_j - 1)] + 5) < v_cost) then begin
          v_cost := (v_current[(v_j - 1)] + 5);
        end;
        if (v_a >= v_b) then begin
          generated_2 := (v_a - v_b);
        end else begin
          generated_2 := (v_b - v_a);
        end;
        v_difference := generated_2;
        v_current[v_j] := (v_cost + v_difference);
      end;
      for v_j := 0 to (65 - 1) do begin
        v_previous[v_j] := v_current[v_j];
      end;
    end;
    v_digest := ((((v_digest * 31) + (11 * v_previous[64])) + v_sensor) mod 16777213);
  end;
  Exit(v_digest);
end;

exports v_benchmark name 'benchmark';

begin
end.
