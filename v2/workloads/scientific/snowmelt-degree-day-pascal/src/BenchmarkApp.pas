library BenchmarkApp;

{$mode objfpc}
{$B-}

var
  v_snow: array[0..47] of LongInt;
  v_frozen: array[0..47] of LongInt;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest: LongInt;
  v_year: LongInt;
  v_basin: LongInt;
  v_day: LongInt;
  v_loose_season: LongInt;
  v_temp: LongInt;
  v_rain: LongInt;
  v_surface: LongInt;
  v_freeze: LongInt;
  generated_0: LongInt;
  v_potential: LongInt;
  generated_1: LongInt;
  v_thaw: LongInt;
  generated_2: LongInt;
  v_water: LongInt;
begin
  FillChar(v_snow, SizeOf(v_snow), 0);
  FillChar(v_frozen, SizeOf(v_frozen), 0);
  v_digest := 17;
  for v_year := 0 to (33 - 1) do begin
    for v_basin := 0 to (48 - 1) do begin
      v_snow[v_basin] := (410 + (v_basin * 13));
      v_frozen[v_basin] := 39;
    end;
    for v_day := 0 to (180 - 1) do begin
      v_loose_season := ((v_day div 6) - 15);
      for v_basin := 0 to (48 - 1) do begin
        v_temp := (((v_loose_season + ((((v_day * 19) + (v_basin * 13)) + (v_year * 17)) mod 17)) - 8) - (v_basin div 11));
        v_rain := (((((v_day * 13) + (v_basin * 31)) + (v_year * 7)) + ((v_day div 19) * 11)) mod 38);
        v_surface := 0;
        if (v_temp <= 0) then begin
          v_snow[v_basin] := (v_snow[v_basin] + v_rain);
          v_freeze := (v_frozen[v_basin] - v_temp);
          if (v_freeze > 90) then begin
            generated_0 := 90;
          end else begin
            generated_0 := v_freeze;
          end;
          v_frozen[v_basin] := generated_0;
        end else begin
          v_potential := ((v_temp * (3 + (v_basin mod 4))) + (v_rain div 3));
          if (v_potential > v_frozen[v_basin]) then begin
            generated_1 := v_frozen[v_basin];
          end else begin
            generated_1 := v_potential;
          end;
          v_thaw := generated_1;
          v_frozen[v_basin] := (v_frozen[v_basin] - v_thaw);
          v_potential := (v_potential - v_thaw);
          if (v_potential > v_snow[v_basin]) then begin
            generated_2 := v_snow[v_basin];
          end else begin
            generated_2 := v_potential;
          end;
          v_water := generated_2;
          v_snow[v_basin] := (v_snow[v_basin] - v_water);
          v_surface := (v_water + v_rain);
        end;
        if ((v_day mod 3) = 0) then begin
          v_digest := (((((v_digest * 31) + (v_surface * 17)) + v_snow[v_basin]) + (v_frozen[v_basin] * 3)) mod 16777213);
        end;
      end;
    end;
  end;
  Exit(v_digest);
end;

exports v_benchmark name 'benchmark';

begin
end.
