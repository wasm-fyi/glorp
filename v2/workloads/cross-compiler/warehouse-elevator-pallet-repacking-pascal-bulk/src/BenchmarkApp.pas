library BenchmarkApp;

{$mode objfpc}

var
  v_mass: array[0..89] of LongInt;
  v_overflow: array[0..89] of LongInt;
  v_transferred: array[0..89] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_run_id, v_bay, v_load_id, v_pieces, v_left, v_routes, v_headroom, v_moved, v_served_bay: LongInt;
begin
  FillChar(v_mass, SizeOf(v_mass), 0);
  FillChar(v_overflow, SizeOf(v_overflow), 0);
  FillChar(v_transferred, SizeOf(v_transferred), 0);
    v_digest := 17;
    v_run_id := 0;
    while (v_run_id < 36) do begin
      v_bay := 0;
      while (v_bay < 90) do begin
        v_mass[v_bay] := 0;
        v_overflow[v_bay] := 0;
        v_transferred[v_bay] := 0;
        v_bay := (v_bay + 1);
      end;
      v_load_id := 0;
      while (v_load_id < 3810) do begin
        v_bay := ((((13 * v_load_id) + (19 * (v_load_id div 7))) + (23 * v_run_id)) mod 90);
        v_pieces := (24 + (((5 * v_load_id) + (11 * v_run_id)) mod 263));
        v_left := v_pieces;
        v_routes := 0;
        while ((v_left > 0) and (v_routes < 4)) do begin
          v_headroom := ((1078 + (((61 * v_bay) + (19 * v_run_id)) mod 642)) - v_mass[v_bay]);
          v_moved := v_left;
          if (v_headroom < v_moved) then begin
            v_moved := v_headroom;
          end;
          v_mass[v_bay] := (v_mass[v_bay] + v_moved);
          v_transferred[v_bay] := (v_transferred[v_bay] + (v_routes * v_moved));
          v_left := (v_left - v_moved);
          v_bay := ((v_bay + 11) mod 90);
          v_routes := (v_routes + 1);
        end;
        v_overflow[v_bay] := (v_overflow[v_bay] + v_left);
        if ((v_load_id mod 7) = 6) then begin
          v_served_bay := (((37 * v_load_id) + v_run_id) mod 90);
          v_mass[v_served_bay] := (v_mass[v_served_bay] div 4);
        end;
        v_load_id := (v_load_id + 1);
      end;
      v_bay := 0;
      while (v_bay < 90) do begin
        v_digest := v_mix(v_digest, ((v_mass[v_bay] + (5 * v_overflow[v_bay])) + v_transferred[v_bay]));
        v_bay := (v_bay + 1);
      end;
      v_run_id := (v_run_id + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
