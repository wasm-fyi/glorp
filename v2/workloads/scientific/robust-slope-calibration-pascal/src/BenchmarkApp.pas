library BenchmarkApp;

{$mode objfpc}
{$B-}

var
  v_readings: array[0..48] of LongInt;
  v_votes: array[0..400] of LongInt;
  v_intercepts: array[0..48] of LongInt;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest: LongInt;
  v_unit: LongInt;
  v_index: LongInt;
  v_reading: LongInt;
  generated_0: LongInt;
  v_trim: LongInt;
  v_population: LongInt;
  v_left: LongInt;
  v_right: LongInt;
  v_distance: LongInt;
  v_slope: LongInt;
  generated_1: LongInt;
  generated_2: LongInt;
  v_limited: LongInt;
  v_median: LongInt;
  v_rank: LongInt;
  v_fitted: LongInt;
  v_slot: LongInt;
  v_i: LongInt;
  v_estimate: LongInt;
  v_place: LongInt;
  v_offset: LongInt;
  v_residual: LongInt;
  v_error: LongInt;
  generated_3: LongInt;
begin
  FillChar(v_readings, SizeOf(v_readings), 0);
  FillChar(v_votes, SizeOf(v_votes), 0);
  FillChar(v_intercepts, SizeOf(v_intercepts), 0);
  v_digest := 17;
  for v_unit := 0 to (119 - 1) do begin
    for v_index := 0 to (401 - 1) do begin
      v_votes[v_index] := 0;
    end;
    for v_reading := 0 to (49 - 1) do begin
      if ((((v_reading * 7) + v_unit) mod 41) < 6) then begin
        generated_0 := (91 + (v_unit mod 17));
      end else begin
        generated_0 := 0;
      end;
      v_trim := generated_0;
      v_readings[v_reading] := (((((71 + ((v_unit + 9) mod 44)) + ((v_reading * (9 + (v_unit mod 53))) div 8)) + (((v_reading * 31) + (v_unit * 19)) mod 23)) - 11) + v_trim);
    end;
    v_population := 0;
    for v_left := 0 to (49 - 1) do begin
      for v_right := (v_left + 1) to (49 - 1) do begin
        v_distance := (v_right - v_left);
        if (v_distance < 4) then begin
          Continue;
        end;
        v_slope := ((8 * (v_readings[v_right] - v_readings[v_left])) div v_distance);
        if (v_slope < (-200)) then begin
          generated_2 := (-200);
        end else begin
          if (v_slope > 200) then begin
            generated_1 := 200;
          end else begin
            generated_1 := v_slope;
          end;
          generated_2 := generated_1;
        end;
        v_limited := generated_2;
        Inc(v_votes[(v_limited + 200)]);
        Inc(v_population);
      end;
    end;
    v_median := ((v_population + 1) div 2);
    v_rank := 0;
    v_fitted := 0;
    for v_slot := 0 to (401 - 1) do begin
      v_rank := (v_rank + v_votes[v_slot]);
      if (v_rank >= v_median) then begin
        v_fitted := (v_slot - 200);
        Break;
      end;
    end;
    for v_i := 0 to (49 - 1) do begin
      v_estimate := (v_readings[v_i] - ((v_fitted * v_i) div 8));
      v_place := v_i;
      while ((v_place > 0) and (v_intercepts[(v_place - 1)] > v_estimate)) do begin
        v_intercepts[v_place] := v_intercepts[(v_place - 1)];
        Dec(v_place);
      end;
      v_intercepts[v_place] := v_estimate;
    end;
    v_offset := v_intercepts[24];
    v_residual := 0;
    for v_i := 0 to (49 - 1) do begin
      v_error := ((v_readings[v_i] - v_offset) - ((v_fitted * v_i) div 8));
      if (v_error < 0) then begin
        generated_3 := (-v_error);
      end else begin
        generated_3 := v_error;
      end;
      v_residual := (v_residual + generated_3);
    end;
    v_digest := (((((v_digest * 31) + (11 * (v_fitted + 200))) + (17 * (v_offset + 1000))) + v_residual) mod 16777213);
  end;
  Exit(v_digest);
end;

exports v_benchmark name 'benchmark';

begin
end.
