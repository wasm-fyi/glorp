library BenchmarkApp;

{$mode objfpc}
{$B-}

var
  v_current: array[0..1279] of LongInt;
  v_source: array[0..1279] of LongInt;
  v_missing: array[0..1279] of LongInt;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest: LongInt;
  v_plate: LongInt;
  v_index: LongInt;
  v_x: LongInt;
  v_y: LongInt;
  v_intensity: LongInt;
  v_center_x: LongInt;
  v_center_y: LongInt;
  v_dx: LongInt;
  v_dy: LongInt;
  v_damaged: Boolean;
  generated_0: LongInt;
  generated_1: LongInt;
  v_iteration_0: LongInt;
begin
  FillChar(v_current, SizeOf(v_current), 0);
  FillChar(v_source, SizeOf(v_source), 0);
  FillChar(v_missing, SizeOf(v_missing), 0);
  v_digest := 17;
  for v_plate := 0 to (27 - 1) do begin
    for v_index := 0 to (1280 - 1) do begin
      v_x := (v_index mod 40);
      v_y := (v_index div 40);
      v_intensity := (((((v_x * 7) + (v_y * 13)) + (v_x * v_y)) + (v_plate * 11)) mod 256);
      v_center_x := (10 + ((v_plate * 3) mod 22));
      v_center_y := (6 + ((v_plate * 5) mod 20));
      v_dx := (v_x - v_center_x);
      v_dy := (v_y - v_center_y);
      v_damaged := (((((v_x > 0) and (v_x < 39)) and (v_y > 0)) and (v_y < 31)) and ((((v_dx * v_dx) * 2) + (v_dy * v_dy)) < 40));
      if v_damaged then begin
        generated_0 := 1;
      end else begin
        generated_0 := 0;
      end;
      v_missing[v_index] := generated_0;
      if v_damaged then begin
        generated_1 := 128;
      end else begin
        generated_1 := v_intensity;
      end;
      v_source[v_index] := generated_1;
      v_current[v_index] := v_source[v_index];
    end;
    for v_iteration_0 := 0 to (28 - 1) do begin
      for v_index := 41 to (1239 - 1) do begin
        if (v_missing[v_index] = 1) then begin
          v_current[v_index] := (((((v_source[(v_index - 1)] + v_source[(v_index + 1)]) + v_source[(v_index - 40)]) + v_source[(v_index + 40)]) + 2) div 4);
        end;
      end;
      for v_index := 41 to (1239 - 1) do begin
        if (v_missing[v_index] = 1) then begin
          v_source[v_index] := v_current[v_index];
        end;
      end;
    end;
    for v_index := 0 to (1280 - 1) do begin
      if (v_missing[v_index] = 1) then begin
        v_digest := ((((v_digest * 31) + (v_index * 3)) + v_current[v_index]) mod 16777213);
      end;
    end;
  end;
  Exit(v_digest);
end;

exports v_benchmark name 'benchmark';

begin
end.
