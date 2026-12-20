library BenchmarkApp;

{$mode objfpc}

var
  v_instructions: array[0..8] of LongInt;
  v_stack_state: array[0..8] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_query_id, v_row, v_matches, v_nulls, v_index, v_depth, v_opcode, v_sample, v_missing, v_limit, v_value, v_left, v_right, v_observed: LongInt;
begin
  FillChar(v_instructions, SizeOf(v_instructions), 0);
  FillChar(v_stack_state, SizeOf(v_stack_state), 0);
    v_digest := 17;
    v_query_id := 0;
    while (v_query_id < 42) do begin
      v_instructions[0] := 0;
      v_instructions[1] := 1;
      v_instructions[2] := (4 + (v_query_id mod 2));
      v_instructions[3] := 2;
      v_instructions[4] := 3;
      v_instructions[5] := (5 - (v_query_id mod 2));
      v_instructions[6] := (4 + ((v_query_id div 2) mod 2));
      v_instructions[7] := 6;
      v_instructions[8] := (6 + (v_query_id mod 2));
      v_row := 0;
      v_matches := 0;
      v_nulls := 0;
      while (v_row < 4096) do begin
        v_index := 0;
        v_depth := 0;
        while (v_index < 9) do begin
          v_opcode := v_instructions[v_index];
          if (v_opcode < 4) then begin
            v_sample := ((((v_row * (53 + (v_opcode * 11))) + ((v_row div 19) * 17)) + (v_query_id * 23)) mod 251);
            v_missing := (((v_row * (31 + (v_opcode * 4))) + (v_query_id * 13)) mod 37);
            v_limit := (61 + (((v_query_id * 11) + (v_opcode * 31)) mod 119));
            v_value := 2;
            if (v_missing > 4) then begin
              v_value := 0;
              if (v_sample > v_limit) then begin
                v_value := 1;
              end;
            end;
            v_stack_state[v_depth] := v_value;
            v_depth := (v_depth + 1);
          end else if (v_opcode < 6) then begin
            v_left := v_stack_state[(v_depth - 2)];
            v_right := v_stack_state[(v_depth - 1)];
            v_value := 2;
            if (v_opcode = 4) then begin
              if ((v_left = 0) or (v_right = 0)) then begin
                v_value := 0;
              end else if ((v_left = 1) and (v_right = 1)) then begin
                v_value := 1;
              end;
            end else begin
              if ((v_left = 1) or (v_right = 1)) then begin
                v_value := 1;
              end else if ((v_left = 0) and (v_right = 0)) then begin
                v_value := 0;
              end;
            end;
            v_depth := (v_depth - 1);
            v_stack_state[(v_depth - 1)] := v_value;
          end else if (v_opcode = 6) then begin
            v_value := v_stack_state[(v_depth - 1)];
            if (v_value < 2) then begin
              v_stack_state[(v_depth - 1)] := (1 - v_value);
            end;
          end else begin
            v_value := v_stack_state[(v_depth - 1)];
            if (v_value = 2) then begin
              v_stack_state[(v_depth - 1)] := 0;
            end;
          end;
          v_observed := v_stack_state[0];
          if (v_index = 8) then begin
            if (v_observed = 1) then begin
              v_matches := (v_matches + 1);
              v_digest := v_mix(v_digest, v_row);
            end else if (v_observed = 2) then begin
              v_nulls := (v_nulls + 1);
            end;
          end;
          v_index := (v_index + 1);
        end;
        v_row := (v_row + 1);
      end;
      v_digest := v_mix(v_digest, v_matches);
      v_digest := v_mix(v_digest, v_nulls);
      v_query_id := (v_query_id + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
