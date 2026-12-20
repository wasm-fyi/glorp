library BenchmarkApp;

{$mode objfpc}

var
  v_left_map: array[0..3071] of LongInt;
  v_right_map: array[0..3071] of LongInt;
  v_product_map: array[0..2303] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_run_id, v_pos, v_row, v_col, v_block_row, v_block_col, v_block_inner, v_value, v_inner, v_largest, v_accumulated: LongInt;
begin
  FillChar(v_left_map, SizeOf(v_left_map), 0);
  FillChar(v_right_map, SizeOf(v_right_map), 0);
  FillChar(v_product_map, SizeOf(v_product_map), 0);
    v_digest := 17;
    v_run_id := 0;
    while (v_run_id < 18) do begin
      v_pos := 0;
      while (v_pos < 3072) do begin
        v_row := (v_pos div 64);
        v_col := (v_pos mod 64);
        v_left_map[v_pos] := ((((((47 * v_row) + (71 * v_col)) + (((v_row div 7) * (v_col div 11)) * 31)) + (v_run_id * 19)) mod 117) - 57);
        v_right_map[v_pos] := ((((((71 * v_row) + (31 * v_col)) + (((v_row div 9) * (v_col div 7)) * 19)) + (v_run_id * 31)) mod 117) - 57);
        v_pos := (v_pos + 1);
      end;
      v_pos := 0;
      while (v_pos < 2304) do begin
        v_product_map[v_pos] := 0;
        v_pos := (v_pos + 1);
      end;
      v_block_row := 0;
      while (v_block_row < 48) do begin
        v_block_col := 0;
        while (v_block_col < 48) do begin
          v_block_inner := 0;
          while (v_block_inner < 64) do begin
            v_row := v_block_row;
            while (v_row < (v_block_row + 8)) do begin
              v_col := v_block_col;
              while (v_col < (v_block_col + 8)) do begin
                v_value := v_product_map[((v_row * 48) + v_col)];
                v_inner := v_block_inner;
                while (v_inner < (v_block_inner + 8)) do begin
                  v_value := (v_value + (v_left_map[((v_row * 64) + v_inner)] * v_right_map[((v_col * 64) + v_inner)]));
                  v_inner := (v_inner + 1);
                end;
                v_product_map[((v_row * 48) + v_col)] := v_value;
                v_col := (v_col + 1);
              end;
              v_row := (v_row + 1);
            end;
            v_block_inner := (v_block_inner + 8);
          end;
          v_block_col := (v_block_col + 8);
        end;
        v_block_row := (v_block_row + 8);
      end;
      v_row := 0;
      while (v_row < 48) do begin
        v_col := 0;
        v_largest := 0;
        v_accumulated := 0;
        while (v_col < 48) do begin
          v_value := v_product_map[((v_row * 48) + v_col)];
          v_accumulated := (v_accumulated + v_value);
          if (v_value < 0) then begin
            v_value := (0 - v_value);
          end;
          if (v_value > v_largest) then begin
            v_largest := v_value;
          end;
          v_col := (v_col + 1);
        end;
        v_digest := v_mix(v_digest, v_largest);
        v_digest := v_mix(v_digest, (v_accumulated + 11000000));
        v_row := (v_row + 1);
      end;
      v_run_id := (v_run_id + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
