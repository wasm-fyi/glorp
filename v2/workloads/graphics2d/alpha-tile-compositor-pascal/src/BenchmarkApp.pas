library BenchmarkApp;

{$mode objfpc}
{$B-}

var
  v_tile: array[0..1535] of LongInt;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest: LongInt;
  v_view: LongInt;
  v_pixel: LongInt;
  v_layer: LongInt;
  v_left: LongInt;
  v_top: LongInt;
  v_width: LongInt;
  v_height: LongInt;
  v_y: LongInt;
  v_x: LongInt;
  v_distance: LongInt;
  v_alpha: LongInt;
  v_luma: LongInt;
  v_sample: LongInt;
begin
  FillChar(v_tile, SizeOf(v_tile), 0);
  v_digest := 17;
  for v_view := 0 to (37 - 1) do begin
    for v_pixel := 0 to (1536 - 1) do begin
      v_tile[v_pixel] := (19 + (((((v_pixel mod 48) * 3) + ((v_pixel div 48) * 11)) + v_view) mod 43));
    end;
    for v_layer := 0 to (6 - 1) do begin
      v_left := ((((v_view * 13) + (v_layer * 5)) mod 44) - 7);
      v_top := ((((v_view * 5) + (v_layer * 11)) mod 36) - 9);
      v_width := (10 + ((v_view + (v_layer * 9)) mod 21));
      v_height := (8 + (((v_view * 7) + (v_layer * 3)) mod 18));
      for v_y := 0 to (32 - 1) do begin
        if ((v_y < v_top) or (v_y >= (v_top + v_height))) then begin
          Continue;
        end;
        for v_x := 0 to (48 - 1) do begin
          if ((v_x < v_left) or (v_x >= (v_left + v_width))) then begin
            Continue;
          end;
          v_distance := (((v_x - v_left) * 11) + ((v_y - v_top) * 29));
          v_alpha := (48 + ((v_distance + (v_layer * 19)) mod 172));
          v_luma := (61 + (((v_layer * 41) + (v_distance * 3)) mod 195));
          v_pixel := ((v_y * 48) + v_x);
          v_tile[v_pixel] := ((((v_alpha * v_luma) + ((255 - v_alpha) * v_tile[v_pixel])) + 127) div 255);
        end;
      end;
    end;
    for v_sample := 0 to (1536 - 1) do begin
      v_digest := ((((v_digest * 31) + v_tile[v_sample]) + (v_sample mod 67)) mod 16777213);
    end;
  end;
  Exit(v_digest);
end;

exports v_benchmark name 'benchmark';

begin
end.
