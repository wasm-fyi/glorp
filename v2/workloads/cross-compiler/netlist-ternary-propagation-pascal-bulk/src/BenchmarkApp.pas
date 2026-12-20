library BenchmarkApp;

{$mode objfpc}

var
  v_node_a: array[0..767] of LongInt;
  v_node_b: array[0..767] of LongInt;
  v_gate_kind: array[0..767] of LongInt;
  v_levels: array[0..767] of LongInt;
  v_previous: array[0..767] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_board, v_node_id, v_pattern, v_seed, v_i, v_j, v_a, v_b, v_op, v_value: LongInt;
begin
  FillChar(v_node_a, SizeOf(v_node_a), 0);
  FillChar(v_node_b, SizeOf(v_node_b), 0);
  FillChar(v_gate_kind, SizeOf(v_gate_kind), 0);
  FillChar(v_levels, SizeOf(v_levels), 0);
  FillChar(v_previous, SizeOf(v_previous), 0);
    v_digest := 17;
    v_board := 0;
    while (v_board < 24) do begin
      v_node_id := 0;
      while (v_node_id < 768) do begin
        v_previous[v_node_id] := 2;
        if (v_node_id >= 32) then begin
          v_node_a[v_node_id] := ((((v_node_id * 17) + ((v_node_id div 31) * 73)) + (v_board * 19)) mod v_node_id);
          v_node_b[v_node_id] := ((((v_node_id * 71) + ((v_node_id div 17) * 31)) + (v_board * 43)) mod v_node_id);
          v_gate_kind[v_node_id] := (((v_node_id * 17) + (v_board * 13)) mod 5);
        end;
        v_node_id := (v_node_id + 1);
      end;
      v_pattern := 0;
      while (v_pattern < 96) do begin
        v_node_id := 0;
        while (v_node_id < 32) do begin
          v_seed := ((((v_node_id * 13) + (v_pattern * (31 + (v_node_id mod 7)))) + (v_board * 19)) mod 43);
          v_levels[v_node_id] := (v_seed mod 2);
          if (v_seed < 7) then begin
            v_levels[v_node_id] := 2;
          end;
          v_node_id := (v_node_id + 1);
        end;
        while (v_node_id < 768) do begin
          v_i := v_node_a[v_node_id];
          v_j := v_node_b[v_node_id];
          v_a := v_levels[v_i];
          v_b := v_levels[v_j];
          v_op := v_gate_kind[v_node_id];
          v_value := 2;
          if (v_op = 0) then begin
            if ((v_a = 0) or (v_b = 0)) then begin
              v_value := 0;
            end else if ((v_a = 1) and (v_b = 1)) then begin
              v_value := 1;
            end;
          end else if (v_op = 1) then begin
            if ((v_a = 1) or (v_b = 1)) then begin
              v_value := 1;
            end else if ((v_a = 0) and (v_b = 0)) then begin
              v_value := 0;
            end;
          end else if (v_op = 2) then begin
            if ((v_a < 2) and (v_b < 2)) then begin
              v_value := ((v_a + v_b) mod 2);
            end;
          end else if (v_op = 3) then begin
            if (v_a < 2) then begin
              v_value := (1 - v_a);
            end;
          end else begin
            if (v_a = v_b) then begin
              v_value := v_a;
            end;
          end;
          v_levels[v_node_id] := v_value;
          if ((v_node_id >= 704) and (v_value <> v_previous[v_node_id])) then begin
            v_digest := v_mix(v_digest, ((v_node_id * 3) + v_value));
          end;
          v_previous[v_node_id] := v_value;
          v_node_id := (v_node_id + 1);
        end;
        v_digest := v_mix(v_digest, v_pattern);
        v_pattern := (v_pattern + 1);
      end;
      v_board := (v_board + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
