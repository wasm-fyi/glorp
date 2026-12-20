library BenchmarkApp;

{$mode objfpc}

var
  v_column_index: array[0..5119] of LongInt;
  v_matrix_entry: array[0..5119] of LongInt;
  v_row_starts: array[0..640] of LongInt;
  v_projection: array[0..639] of LongInt;
  v_estimate: array[0..511] of LongInt;
  v_gradient: array[0..511] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_frame, v_row, v_used, v_count, v_entry, v_column, v_iteration, v_end_row, v_s, v_corrected: LongInt;
begin
  FillChar(v_column_index, SizeOf(v_column_index), 0);
  FillChar(v_matrix_entry, SizeOf(v_matrix_entry), 0);
  FillChar(v_row_starts, SizeOf(v_row_starts), 0);
  FillChar(v_projection, SizeOf(v_projection), 0);
  FillChar(v_estimate, SizeOf(v_estimate), 0);
  FillChar(v_gradient, SizeOf(v_gradient), 0);
    v_digest := 17;
    v_frame := 0;
    while (v_frame < 18) do begin
      v_row := 0;
      v_used := 0;
      while (v_row < 640) do begin
        v_row_starts[v_row] := v_used;
        v_count := (2 + (((v_row * 19) + (v_frame * 11)) mod 7));
        v_entry := 0;
        while (v_entry < v_count) do begin
          v_column_index[v_used] := ((((v_row * 17) + ((v_entry * v_entry) * 23)) + (v_frame * 7)) mod 512);
          v_matrix_entry[v_used] := (1 + ((((v_row * 13) + (v_entry * 29)) + v_frame) mod 11));
          v_used := (v_used + 1);
          v_entry := (v_entry + 1);
        end;
        v_projection[v_row] := 0;
        v_row := (v_row + 1);
      end;
      v_row_starts[640] := v_used;
      v_column := 0;
      while (v_column < 512) do begin
        v_estimate[v_column] := (((v_column * 97) + (v_frame * 19)) mod 251);
        v_gradient[v_column] := 0;
        v_column := (v_column + 1);
      end;
      v_iteration := 0;
      while (v_iteration < 24) do begin
        v_row := 0;
        while (v_row < 640) do begin
          v_entry := v_row_starts[v_row];
          v_end_row := v_row_starts[(v_row + 1)];
          v_s := 0;
          while (v_entry < v_end_row) do begin
            v_column := v_column_index[v_entry];
            v_s := (v_s + (v_matrix_entry[v_entry] * v_estimate[v_column]));
            v_entry := (v_entry + 1);
          end;
          v_projection[v_row] := (v_s * (1 + (v_row mod 5)));
          v_row := (v_row + 1);
        end;
        v_row := 0;
        while (v_row < 640) do begin
          v_entry := v_row_starts[v_row];
          v_end_row := v_row_starts[(v_row + 1)];
          while (v_entry < v_end_row) do begin
            v_column := v_column_index[v_entry];
            v_gradient[v_column] := (v_gradient[v_column] + (v_matrix_entry[v_entry] * v_projection[v_row]));
            v_entry := (v_entry + 1);
          end;
          v_row := (v_row + 1);
        end;
        v_column := 0;
        while (v_column < 512) do begin
          v_corrected := (v_gradient[v_column] + (97 * v_estimate[v_column]));
          v_estimate[v_column] := (((v_corrected div 37) + (v_column * 17)) mod 251);
          v_gradient[v_column] := 0;
          v_column := (v_column + 1);
        end;
        v_iteration := (v_iteration + 1);
      end;
      v_column := 0;
      while (v_column < 512) do begin
        v_digest := v_mix(v_digest, v_estimate[v_column]);
        v_column := (v_column + 1);
      end;
      v_row := 0;
      while (v_row < 640) do begin
        v_digest := v_mix(v_digest, v_projection[v_row]);
        v_row := (v_row + 1);
      end;
      v_frame := (v_frame + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
