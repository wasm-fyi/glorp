library BenchmarkApp;

{$mode objfpc}

var
  v_feature_id: array[0..743] of LongInt;
  v_thresholds: array[0..743] of LongInt;
  v_missing_direction: array[0..743] of LongInt;
  v_leaf_class: array[0..767] of LongInt;
  v_sensors: array[0..15] of LongInt;
  v_scores: array[0..7] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_scenario, v_tree, v_node_id, v_index, v_leaf, v_observation, v_field, v_class_id, v_value, v_direction, v_predicted: LongInt;
begin
  FillChar(v_feature_id, SizeOf(v_feature_id), 0);
  FillChar(v_thresholds, SizeOf(v_thresholds), 0);
  FillChar(v_missing_direction, SizeOf(v_missing_direction), 0);
  FillChar(v_leaf_class, SizeOf(v_leaf_class), 0);
  FillChar(v_sensors, SizeOf(v_sensors), 0);
  FillChar(v_scores, SizeOf(v_scores), 0);
    v_digest := 17;
    v_scenario := 0;
    while (v_scenario < 22) do begin
      v_tree := 0;
      while (v_tree < 24) do begin
        v_node_id := 0;
        while (v_node_id < 31) do begin
          v_index := ((v_tree * 31) + v_node_id);
          v_feature_id[v_index] := ((((v_tree * 19) + (v_node_id * 31)) + (v_scenario * 13)) mod 16);
          v_thresholds[v_index] := (80 + ((((v_index * 97) + (v_scenario * 83)) + ((v_index div 17) * 31)) mod 364));
          v_missing_direction[v_index] := ((((v_tree * 71) + (v_node_id * 59)) + (v_scenario * 43)) mod 2);
          v_node_id := (v_node_id + 1);
        end;
        v_leaf := 0;
        while (v_leaf < 32) do begin
          v_index := ((v_tree * 32) + v_leaf);
          v_leaf_class[v_index] := ((((v_index * 13) + ((v_index div 19) * 17)) + (v_scenario * 19)) mod 8);
          v_leaf := (v_leaf + 1);
        end;
        v_tree := (v_tree + 1);
      end;
      v_observation := 0;
      while (v_observation < 1024) do begin
        v_field := 0;
        while (v_field < 16) do begin
          v_sensors[v_field] := ((((v_observation * (13 + (v_field * 17))) + (v_scenario * 31)) + ((v_observation div 23) * 19)) mod 512);
          if (((((v_observation * 31) + (v_field * 37)) + (v_scenario * 23)) mod 43) < 8) then begin
            v_sensors[v_field] := (-1);
          end;
          v_field := (v_field + 1);
        end;
        v_class_id := 0;
        while (v_class_id < 8) do begin
          v_scores[v_class_id] := 0;
          v_class_id := (v_class_id + 1);
        end;
        v_tree := 0;
        while (v_tree < 24) do begin
          v_node_id := 0;
          while (v_node_id < 31) do begin
            v_index := ((v_tree * 31) + v_node_id);
            v_field := v_feature_id[v_index];
            v_value := v_sensors[v_field];
            v_direction := v_missing_direction[v_index];
            if (v_value >= 0) then begin
              v_direction := 0;
              if (v_value > v_thresholds[v_index]) then begin
                v_direction := 1;
              end;
            end;
            v_node_id := (((2 * v_node_id) + v_direction) + 1);
          end;
          v_class_id := v_leaf_class[(((v_tree * 32) + v_node_id) - 31)];
          v_scores[v_class_id] := ((v_scores[v_class_id] + 1) + (v_tree mod 4));
          v_tree := (v_tree + 1);
        end;
        v_predicted := 0;
        v_class_id := 1;
        while (v_class_id < 8) do begin
          if (v_scores[v_class_id] > v_scores[v_predicted]) then begin
            v_predicted := v_class_id;
          end;
          v_class_id := (v_class_id + 1);
        end;
        v_digest := v_mix(v_digest, ((v_predicted * 128) + v_scores[v_predicted]));
        v_observation := (v_observation + 1);
      end;
      v_scenario := (v_scenario + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
