library BenchmarkApp;

{$mode objfpc}
{$B-}

var
  v_generation: array[0..4095] of LongInt;
  v_dirty: array[0..1364] of LongInt;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest: LongInt;
  v_scene: LongInt;
  v_i: LongInt;
  v_frame: LongInt;
  v_change: LongInt;
  v_x: LongInt;
  v_y: LongInt;
  v_side: LongInt;
  v_base: LongInt;
  v_row: LongInt;
  v_col: LongInt;
  v_total: LongInt;
begin
  FillChar(v_generation, SizeOf(v_generation), 0);
  FillChar(v_dirty, SizeOf(v_dirty), 0);
  v_digest := 17;
  for v_scene := 0 to (29 - 1) do begin
    for v_i := 0 to (4096 - 1) do begin
      v_generation[v_i] := 0;
    end;
    for v_frame := 1 to (87 - 1) do begin
      for v_change := 0 to (42 - 1) do begin
        v_x := ((((v_change * 71) + (v_frame * 17)) + (v_scene * 31)) mod 64);
        v_y := ((((v_change * 11) + (v_frame * 41)) + (v_scene * 23)) mod 64);
        if (v_generation[((v_y * 64) + v_x)] = v_frame) then begin
          Continue;
        end;
        v_generation[((v_y * 64) + v_x)] := v_frame;
        v_side := 32;
        v_base := 0;
        v_row := (v_y div 2);
        v_col := (v_x div 2);
        while (v_side > 0) do begin
          v_dirty[((v_base + (v_row * v_side)) + v_col)] := (v_frame + (v_scene * 87));
          v_base := (v_base + (v_side * v_side));
          v_side := (v_side div 2);
          v_row := (v_row div 2);
          v_col := (v_col div 2);
        end;
      end;
      v_total := 0;
      for v_i := 0 to (1365 - 1) do begin
        if (v_dirty[v_i] = (v_frame + (v_scene * 87))) then begin
          v_total := (v_total + (1 + (v_i mod 31)));
        end;
      end;
      v_digest := ((((v_digest * 31) + (13 * v_total)) + v_frame) mod 16777213);
    end;
  end;
  Exit(v_digest);
end;

exports v_benchmark name 'benchmark';

begin
end.
