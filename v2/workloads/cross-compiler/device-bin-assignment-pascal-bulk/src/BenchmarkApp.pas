library BenchmarkApp;

{$mode objfpc}

var
  v_cost_matrix: array[0..4224] of LongInt;
  v_row_potential: array[0..64] of LongInt;
  v_col_potential: array[0..64] of LongInt;
  v_assignment: array[0..64] of LongInt;
  v_predecessor: array[0..64] of LongInt;
  v_best_slack: array[0..64] of LongInt;
  v_visited: array[0..64] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_shift_id, v_row, v_col, v_distance, v_congestion, v_cursor, v_searching, v_candidate_row, v_increment, v_next_cursor, v_reduced, v_assigned_row, v_previous_col, v_total: LongInt;
begin
  FillChar(v_cost_matrix, SizeOf(v_cost_matrix), 0);
  FillChar(v_row_potential, SizeOf(v_row_potential), 0);
  FillChar(v_col_potential, SizeOf(v_col_potential), 0);
  FillChar(v_assignment, SizeOf(v_assignment), 0);
  FillChar(v_predecessor, SizeOf(v_predecessor), 0);
  FillChar(v_best_slack, SizeOf(v_best_slack), 0);
  FillChar(v_visited, SizeOf(v_visited), 0);
    v_digest := 17;
    v_shift_id := 0;
    while (v_shift_id < 22) do begin
      v_row := 0;
      while (v_row <= 64) do begin
        v_assignment[v_row] := 0;
        v_row_potential[v_row] := 0;
        v_col_potential[v_row] := 0;
        v_col := 1;
        while (v_col <= 64) do begin
          v_distance := (v_row - v_col);
          v_congestion := ((((v_row * 19) + (v_col * 31)) + (v_shift_id * 13)) mod 103);
          v_cost_matrix[((v_row * 65) + v_col)] := (((v_distance * v_distance) + v_congestion) + (((v_row * v_col) + v_shift_id) mod 127));
          v_col := (v_col + 1);
        end;
        v_row := (v_row + 1);
      end;
      v_row := 1;
      while (v_row <= 64) do begin
        v_assignment[0] := v_row;
        v_cursor := 0;
        v_col := 0;
        while (v_col <= 64) do begin
          v_visited[v_col] := 0;
          v_best_slack[v_col] := 1000000;
          v_col := (v_col + 1);
        end;
        v_searching := 1;
        while (v_searching > 0) do begin
          v_visited[v_cursor] := 1;
          v_candidate_row := v_assignment[v_cursor];
          v_increment := 1000000;
          v_next_cursor := 0;
          v_col := 1;
          while (v_col <= 64) do begin
            if (v_visited[v_col] = 0) then begin
              v_reduced := ((v_cost_matrix[((v_candidate_row * 65) + v_col)] - v_row_potential[v_candidate_row]) - v_col_potential[v_col]);
              if (v_reduced < v_best_slack[v_col]) then begin
                v_best_slack[v_col] := v_reduced;
                v_predecessor[v_col] := v_cursor;
              end;
              if (v_best_slack[v_col] < v_increment) then begin
                v_increment := v_best_slack[v_col];
                v_next_cursor := v_col;
              end;
            end;
            v_col := (v_col + 1);
          end;
          v_col := 0;
          while (v_col <= 64) do begin
            if (v_visited[v_col] > 0) then begin
              v_assigned_row := v_assignment[v_col];
              v_row_potential[v_assigned_row] := (v_row_potential[v_assigned_row] + v_increment);
              v_col_potential[v_col] := (v_col_potential[v_col] - v_increment);
            end else begin
              v_best_slack[v_col] := (v_best_slack[v_col] - v_increment);
            end;
            v_col := (v_col + 1);
          end;
          v_cursor := v_next_cursor;
          if (v_assignment[v_cursor] = 0) then begin
            v_searching := 0;
          end;
        end;
        while (v_cursor > 0) do begin
          v_previous_col := v_predecessor[v_cursor];
          v_assignment[v_cursor] := v_assignment[v_previous_col];
          v_cursor := v_previous_col;
        end;
        v_row := (v_row + 1);
      end;
      v_col := 1;
      v_total := 0;
      while (v_col <= 64) do begin
        v_row := v_assignment[v_col];
        v_total := (v_total + v_cost_matrix[((v_row * 65) + v_col)]);
        v_col := (v_col + 1);
      end;
      v_digest := v_mix(v_digest, v_total);
      v_shift_id := (v_shift_id + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
