library BenchmarkApp;

{$mode objfpc}

var
  v_occupancy: array[0..3071] of LongInt;
  v_weight_map: array[0..3071] of LongInt;
  v_feature_x: array[0..175] of LongInt;
  v_feature_y: array[0..175] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_map_tile, v_pos, v_col, v_row, v_feature, v_x, v_y, v_width, v_height, v_chosen, v_best_x, v_best_y, v_winning, v_anchor, v_left, v_top, v_score: LongInt;
begin
  FillChar(v_occupancy, SizeOf(v_occupancy), 0);
  FillChar(v_weight_map, SizeOf(v_weight_map), 0);
  FillChar(v_feature_x, SizeOf(v_feature_x), 0);
  FillChar(v_feature_y, SizeOf(v_feature_y), 0);
    v_digest := 17;
    v_map_tile := 0;
    while (v_map_tile < 18) do begin
      v_pos := 0;
      while (v_pos < 3072) do begin
        v_occupancy[v_pos] := 0;
        v_col := (v_pos mod 64);
        v_row := (v_pos div 64);
        v_weight_map[v_pos] := (((((v_col * 17) + (v_row * 29)) + (v_map_tile * 47)) + (((v_col div 7) * (v_row div 5)) * 13)) mod 11);
        v_pos := (v_pos + 1);
      end;
      v_feature := 0;
      while (v_feature < 176) do begin
        v_x := ((((v_feature * 73) + (((v_feature div 13) * v_map_tile) * 17)) + (v_map_tile * 19)) mod 64);
        v_y := ((((v_feature * 31) + (((v_feature div 11) * v_map_tile) * 17)) + (v_map_tile * 73)) mod 48);
        if (((v_feature + v_map_tile) mod 5) < 3) then begin
          v_x := (21 + (((v_feature * 97) + (v_map_tile * 17)) mod 24));
          v_y := (12 + (((v_feature * 53) + (v_map_tile * 43)) mod 21));
        end;
        v_feature_x[v_feature] := v_x;
        v_feature_y[v_feature] := v_y;
        v_occupancy[((v_y * 64) + v_x)] := (v_occupancy[((v_y * 64) + v_x)] + 1);
        v_feature := (v_feature + 1);
      end;
      v_feature := 0;
      while (v_feature < 176) do begin
        v_width := (4 + (((v_feature * 13) + (v_map_tile * 17)) mod 18));
        v_height := (2 + (((v_feature * 43) + (v_map_tile * 31)) mod 5));
        v_chosen := 8;
        v_best_x := 0;
        v_best_y := 0;
        v_winning := 1000000;
        v_anchor := 0;
        while (v_anchor < 8) do begin
          v_left := v_feature_x[v_feature];
          v_top := v_feature_y[v_feature];
          if ((v_anchor mod 4) = 0) then begin
            v_left := (v_left + 2);
          end else if ((v_anchor mod 4) = 1) then begin
            v_left := ((v_left - v_width) - 1);
          end else if ((v_anchor mod 4) = 2) then begin
            v_left := (v_left - (v_width div 2));
          end else begin
            v_left := (v_left - (v_width div 3));
          end;
          if (v_anchor < 4) then begin
            v_top := (v_top + 1);
          end else begin
            v_top := ((v_top - v_height) - 1);
          end;
          if ((v_left >= 0) and (v_top >= 0) and ((v_left + v_width) <= 64) and ((v_top + v_height) <= 48)) then begin
            v_score := v_anchor;
            v_row := 0;
            while (v_row < v_height) do begin
              v_col := 0;
              while (v_col < v_width) do begin
                v_pos := ((((v_top + v_row) * 64) + v_left) + v_col);
                v_score := ((v_score + v_weight_map[v_pos]) + (v_occupancy[v_pos] * 31));
                v_col := (v_col + 1);
              end;
              v_row := (v_row + 1);
            end;
            if (v_score < v_winning) then begin
              v_winning := v_score;
              v_chosen := v_anchor;
              v_best_x := v_left;
              v_best_y := v_top;
            end;
          end;
          v_anchor := (v_anchor + 1);
        end;
        v_digest := v_mix(v_digest, v_chosen);
        if (v_chosen < 8) then begin
          v_row := 0;
          while (v_row < v_height) do begin
            v_col := 0;
            while (v_col < v_width) do begin
              v_pos := ((((v_best_y + v_row) * 64) + v_best_x) + v_col);
              v_occupancy[v_pos] := (v_occupancy[v_pos] + 1);
              v_col := (v_col + 1);
            end;
            v_row := (v_row + 1);
          end;
          v_digest := v_mix(v_digest, v_winning);
          v_digest := v_mix(v_digest, ((v_best_y * 64) + v_best_x));
        end;
        v_feature := (v_feature + 1);
      end;
      v_map_tile := (v_map_tile + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
