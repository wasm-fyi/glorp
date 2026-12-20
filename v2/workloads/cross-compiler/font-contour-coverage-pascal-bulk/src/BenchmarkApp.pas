library BenchmarkApp;

{$mode objfpc}

var
  v_vertices_x: array[0..19] of LongInt;
  v_vertices_y: array[0..19] of LongInt;
  v_crossings: array[0..19] of LongInt;
  v_coverage: array[0..63] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_glyph, v_vertex, v_x, v_y, v_row, v_col, v_subpixel, v_position, v_n, v_next_vertex, v_low, v_high, v_y_low, v_y_high, v_x_low, v_x_high, v_dy, v_numerator, v_crossing, v_slot, v_moving, v_pair_index, v_px, v_stop: LongInt;
begin
  FillChar(v_vertices_x, SizeOf(v_vertices_x), 0);
  FillChar(v_vertices_y, SizeOf(v_vertices_y), 0);
  FillChar(v_crossings, SizeOf(v_crossings), 0);
  FillChar(v_coverage, SizeOf(v_coverage), 0);
    v_digest := 17;
    v_glyph := 0;
    while (v_glyph < 48) do begin
      v_vertex := 0;
      while (v_vertex < 20) do begin
        v_x := (18 + (((v_vertex * 37) + (v_glyph * 17)) mod 29));
        v_y := (8 + (((v_vertex * 73) + (v_glyph * 23)) mod 112));
        if ((v_vertex mod 10) >= 5) then begin
          v_x := (102 - v_x);
        end;
        v_vertices_x[v_vertex] := v_x;
        v_vertices_y[v_vertex] := v_y;
        v_vertex := (v_vertex + 1);
      end;
      v_row := 0;
      while (v_row < 64) do begin
        v_col := 0;
        while (v_col < 64) do begin
          v_coverage[v_col] := 0;
          v_col := (v_col + 1);
        end;
        v_subpixel := 0;
        while (v_subpixel < 2) do begin
          v_position := ((2 * v_row) + v_subpixel);
          v_n := 0;
          v_vertex := 0;
          while (v_vertex < 20) do begin
            v_next_vertex := (v_vertex + 1);
            if ((v_vertex mod 10) = 9) then begin
              v_next_vertex := (v_vertex - 9);
            end;
            v_low := v_vertex;
            v_high := v_next_vertex;
            if (v_vertices_y[v_low] > v_vertices_y[v_high]) then begin
              v_low := v_next_vertex;
              v_high := v_vertex;
            end;
            v_y_low := v_vertices_y[v_low];
            v_y_high := v_vertices_y[v_high];
            if ((v_position >= v_y_low) and (v_position < v_y_high)) then begin
              v_x_low := v_vertices_x[v_low];
              v_x_high := v_vertices_x[v_high];
              v_dy := (v_y_high - v_y_low);
              v_numerator := ((v_x_low * (v_y_high - v_position)) + (v_x_high * (v_position - v_y_low)));
              v_crossing := (v_numerator div v_dy);
              v_slot := v_n;
              v_moving := 1;
              while ((v_slot > 0) and (v_moving > 0)) do begin
                if (v_crossings[(v_slot - 1)] > v_crossing) then begin
                  v_crossings[v_slot] := v_crossings[(v_slot - 1)];
                  v_slot := (v_slot - 1);
                end else begin
                  v_moving := 0;
                end;
              end;
              v_crossings[v_slot] := v_crossing;
              v_n := (v_n + 1);
            end;
            v_vertex := (v_vertex + 1);
          end;
          v_pair_index := 0;
          while ((v_pair_index + 1) < v_n) do begin
            v_px := v_crossings[v_pair_index];
            v_stop := v_crossings[(v_pair_index + 1)];
            while (v_px < v_stop) do begin
              v_col := (v_px div 2);
              v_coverage[v_col] := (v_coverage[v_col] + 1);
              v_px := (v_px + 1);
            end;
            v_pair_index := (v_pair_index + 2);
          end;
          v_subpixel := (v_subpixel + 1);
        end;
        v_col := 0;
        while (v_col < 64) do begin
          v_digest := v_mix(v_digest, v_coverage[v_col]);
          v_col := (v_col + 1);
        end;
        v_row := (v_row + 1);
      end;
      v_glyph := (v_glyph + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
