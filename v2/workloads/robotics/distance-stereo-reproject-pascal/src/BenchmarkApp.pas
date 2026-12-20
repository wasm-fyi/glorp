library BenchmarkApp;

{$mode objfpc}
{$B-}

var
  v_disparity: array[0..1535] of LongInt;
  v_depth: array[0..1535] of LongInt;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest: LongInt;
  v_capture: LongInt;
  v_i: LongInt;
  v_x: LongInt;
  v_y: LongInt;
  v_missing: Boolean;
  generated_0: LongInt;
  v_distance: LongInt;
  v_left: LongInt;
  v_right: LongInt;
  v_lateral: LongInt;
  v_dig: LongInt;
begin
  FillChar(v_disparity, SizeOf(v_disparity), 0);
  FillChar(v_depth, SizeOf(v_depth), 0);
  v_digest := 17;
  for v_capture := 0 to (49 - 1) do begin
    for v_i := 0 to (1536 - 1) do begin
      v_x := (v_i mod 64);
      v_y := (v_i div 64);
      v_missing := (((((v_x * 13) + (v_y * 17)) + (v_capture * 5)) mod 19) < 2);
      if v_missing then begin
        generated_0 := 0;
      end else begin
        generated_0 := (16 + ((((v_x * 9) + (v_y * 29)) + (v_capture * 31)) mod 71));
      end;
      v_disparity[v_i] := generated_0;
    end;
    for v_y := 0 to (24 - 1) do begin
      for v_x := 0 to (64 - 1) do begin
        v_i := ((v_y * 64) + v_x);
        v_distance := v_disparity[v_i];
        if (((v_distance = 0) and (v_x > 0)) and (v_x < 63)) then begin
          v_left := v_disparity[(v_i - 1)];
          v_right := v_disparity[(v_i + 1)];
          if ((((v_left > 0) and (v_right > 0)) and ((v_left - v_right) < 24)) and ((v_right - v_left) < 24)) then begin
            v_distance := (((v_left + v_right) + 1) div 2);
          end;
        end;
        if (v_distance = 0) then begin
          v_depth[v_i] := 0;
        end else begin
          v_depth[v_i] := ((92160 + (v_distance div 2)) div v_distance);
        end;
      end;
    end;
    for v_i := 0 to (1536 - 1) do begin
      if (v_depth[v_i] <> 0) then begin
        v_lateral := ((((v_i mod 64) - 32) * v_depth[v_i]) div 384);
        v_dig := ((v_depth[v_i] + v_lateral) + 1);
        v_digest := (((v_digest * 31) + v_dig) mod 16777213);
      end;
    end;
  end;
  Exit(v_digest);
end;

exports v_benchmark name 'benchmark';

begin
end.
