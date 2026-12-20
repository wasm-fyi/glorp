library BenchmarkApp;

{$mode objfpc}

var
  v_head_weight: array[0..256] of LongInt;
  v_next_edge: array[0..3072] of LongInt;
  v_from_node: array[0..3072] of LongInt;
  v_to_node: array[0..3072] of LongInt;
  v_leader: array[0..511] of LongInt;
  v_size_group: array[0..511] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_district, v_weight, v_node_id, v_edge, v_from_id, v_to_id, v_connected, v_total, v_a, v_b, v_prior, v_swap: LongInt;
begin
  FillChar(v_head_weight, SizeOf(v_head_weight), 0);
  FillChar(v_next_edge, SizeOf(v_next_edge), 0);
  FillChar(v_from_node, SizeOf(v_from_node), 0);
  FillChar(v_to_node, SizeOf(v_to_node), 0);
  FillChar(v_leader, SizeOf(v_leader), 0);
  FillChar(v_size_group, SizeOf(v_size_group), 0);
    v_digest := 17;
    v_district := 0;
    while (v_district < 24) do begin
      v_weight := 0;
      while (v_weight < 257) do begin
        v_head_weight[v_weight] := 0;
        v_weight := (v_weight + 1);
      end;
      v_node_id := 0;
      while (v_node_id < 512) do begin
        v_leader[v_node_id] := v_node_id;
        v_size_group[v_node_id] := 1;
        v_node_id := (v_node_id + 1);
      end;
      v_edge := 1;
      while (v_edge <= 3072) do begin
        v_from_id := ((((v_edge * 31) + ((v_edge div 19) * 71)) + (v_district * 43)) mod 512);
        v_to_id := (((v_from_id + 1) + (((v_edge * 173) + (v_district * 13)) mod 511)) mod 512);
        v_weight := (1 + ((((v_edge * 97) + ((v_edge div 37) * 29)) + (v_district * 137)) mod 256));
        if (v_edge <= 512) then begin
          v_from_id := (v_edge - 1);
          v_to_id := (v_edge mod 512);
        end;
        v_from_node[v_edge] := v_from_id;
        v_to_node[v_edge] := v_to_id;
        v_next_edge[v_edge] := v_head_weight[v_weight];
        v_head_weight[v_weight] := v_edge;
        v_edge := (v_edge + 1);
      end;
      v_connected := 0;
      v_total := 0;
      v_weight := 1;
      while ((v_weight < 257) and (v_connected < 511)) do begin
        v_edge := v_head_weight[v_weight];
        while ((v_edge > 0) and (v_connected < 511)) do begin
          v_a := v_from_node[v_edge];
          v_b := v_to_node[v_edge];
          while (v_leader[v_a] <> v_a) do begin
            v_prior := v_leader[v_a];
            v_leader[v_a] := v_leader[v_prior];
            v_a := v_leader[v_a];
          end;
          while (v_leader[v_b] <> v_b) do begin
            v_prior := v_leader[v_b];
            v_leader[v_b] := v_leader[v_prior];
            v_b := v_leader[v_b];
          end;
          if (v_a <> v_b) then begin
            if (v_size_group[v_a] < v_size_group[v_b]) then begin
              v_swap := v_a;
              v_a := v_b;
              v_b := v_swap;
            end;
            v_leader[v_b] := v_a;
            v_size_group[v_a] := (v_size_group[v_a] + v_size_group[v_b]);
            v_connected := (v_connected + 1);
            v_total := (v_total + v_weight);
          end;
          v_edge := v_next_edge[v_edge];
        end;
        v_weight := (v_weight + 1);
      end;
      v_digest := v_mix(v_digest, v_total);
      v_digest := v_mix(v_digest, v_connected);
      v_district := (v_district + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
