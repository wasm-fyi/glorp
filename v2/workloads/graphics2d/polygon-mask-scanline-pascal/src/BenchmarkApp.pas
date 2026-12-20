library BenchmarkApp;

{$mode objfpc}
{$B-}

var
  v_x: array[0..11] of LongInt;
  v_y: array[0..11] of LongInt;
  v_crossing: array[0..11] of LongInt;
  v_raster: array[0..4607] of LongInt;

procedure v_blend(v_asset: LongInt; v_layer: LongInt); forward;
function v_benchmark: LongInt; cdecl; forward;

procedure v_blend(v_asset: LongInt; v_layer: LongInt);
var
  v_cx: LongInt;
  v_cy: LongInt;
  v_outer: LongInt;
  v_inner: LongInt;
  v_opacity: LongInt;
  v_foreground: LongInt;
  v_row: LongInt;
  v_hits: LongInt;
  v_ordinate: LongInt;
  v_edge: LongInt;
  v_next: LongInt;
  v_lower: LongInt;
  v_upper: LongInt;
  v_height: LongInt;
  v_numerator: LongInt;
  v_boundary: LongInt;
  v_spot: LongInt;
  v_leftEdge: LongInt;
  v_column: LongInt;
  v_cell: LongInt;
begin
  v_cx := (38 + (((v_asset * 7) + (v_layer * 3)) mod 18));
  v_cy := (18 + (((v_asset * 7) + (v_layer * 5)) mod 12));
  v_outer := (10 + (((v_asset * 11) + (v_layer * 7)) mod 17));
  v_inner := (4 + (((v_asset * 13) + (v_layer * 2)) mod 8));
  v_x[0] := (v_cx - v_outer);
  v_y[0] := (v_cy - 2);
  v_x[1] := (v_cx - v_inner);
  v_y[1] := (v_cy - 4);
  v_x[2] := (v_cx - ((v_outer * 2) div 3));
  v_y[2] := (v_cy - ((v_outer * 2) div 3));
  v_x[3] := v_cx;
  v_y[3] := (v_cy - v_inner);
  v_x[4] := (v_cx + ((v_outer * 2) div 3));
  v_y[4] := (v_cy - ((v_outer * 2) div 3));
  v_x[5] := (v_cx + v_inner);
  v_y[5] := (v_cy - 3);
  v_x[6] := (v_cx + v_outer);
  v_y[6] := v_cy;
  v_x[7] := (v_cx + v_inner);
  v_y[7] := (v_cy + 3);
  v_x[8] := (v_cx + ((v_outer * 2) div 3));
  v_y[8] := (v_cy + ((v_outer * 2) div 3));
  v_x[9] := v_cx;
  v_y[9] := (v_cy + v_inner);
  v_x[10] := (v_cx - ((v_outer * 2) div 3));
  v_y[10] := (v_cy + ((v_outer * 2) div 3));
  v_x[11] := (v_cx - v_inner);
  v_y[11] := (v_cy + 4);
  v_opacity := (47 + (((v_asset * 5) + (v_layer * 23)) mod 128));
  v_foreground := (64 + (((v_asset * 13) + (v_layer * 31)) mod 192));
  for v_row := 0 to (48 - 1) do begin
    v_hits := 0;
    v_ordinate := ((v_row * 2) + 1);
    for v_edge := 0 to (12 - 1) do begin
      v_next := ((v_edge + 1) mod 12);
      v_lower := v_edge;
      v_upper := v_next;
      if (v_y[v_lower] > v_y[v_upper]) then begin
        v_lower := v_next;
        v_upper := v_edge;
      end;
      if (((2 * v_y[v_lower]) <= v_ordinate) and (v_ordinate < (2 * v_y[v_upper]))) then begin
        v_height := (2 * (v_y[v_upper] - v_y[v_lower]));
        v_numerator := (((2 * v_x[v_lower]) * v_height) + ((2 * (v_x[v_upper] - v_x[v_lower])) * (v_ordinate - (2 * v_y[v_lower]))));
        v_boundary := (((v_numerator + v_height) - 1) div (2 * v_height));
        v_spot := v_hits;
        while ((v_spot > 0) and (v_boundary < v_crossing[(v_spot - 1)])) do begin
          v_crossing[v_spot] := v_crossing[(v_spot - 1)];
          Dec(v_spot);
        end;
        v_crossing[v_spot] := v_boundary;
        Inc(v_hits);
      end;
    end;
    v_leftEdge := 0;
    while ((v_leftEdge + 1) < v_hits) do begin
      for v_column := v_crossing[v_leftEdge] to (v_crossing[(v_leftEdge + 1)] - 1) do begin
        v_cell := ((v_row * 96) + v_column);
        v_raster[v_cell] := ((((v_raster[v_cell] * (255 - v_opacity)) + (v_foreground * v_opacity)) + 127) div 255);
      end;
      v_leftEdge := (v_leftEdge + 2);
    end;
  end;
end;

function v_benchmark: LongInt; cdecl;
var
  v_digest: LongInt;
  v_asset: LongInt;
  v_cell: LongInt;
  v_layer: LongInt;
begin
  FillChar(v_x, SizeOf(v_x), 0);
  FillChar(v_y, SizeOf(v_y), 0);
  FillChar(v_crossing, SizeOf(v_crossing), 0);
  FillChar(v_raster, SizeOf(v_raster), 0);
  v_digest := 17;
  for v_asset := 0 to (31 - 1) do begin
    for v_cell := 0 to (4608 - 1) do begin
      v_raster[v_cell] := (((((v_cell mod 96) * 3) + ((v_cell div 96) * 7)) + (v_asset * 13)) mod 53);
    end;
    for v_layer := 0 to (8 - 1) do begin
      v_blend(v_asset, v_layer);
    end;
    for v_cell := 0 to (4608 - 1) do begin
      v_digest := ((((v_digest * 31) + v_raster[v_cell]) + (v_cell mod 17)) mod 16777213);
    end;
  end;
  Exit(v_digest);
end;

exports v_benchmark name 'benchmark';

begin
end.
