library BenchmarkApp;

{$mode objfpc}

var
  v_dependency_left: array[0..1359] of LongInt;
  v_dependency_right: array[0..1359] of LongInt;
  v_invalidation: array[0..1359] of LongInt;
  v_visited_pass: array[0..1359] of LongInt;
  v_job_duration: array[0..1359] of LongInt;
  v_schedule: array[0..1359] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_checkout_id, v_node_id, v_stage, v_parent_base, v_stripe, v_update, v_leaf, v_lower, v_wave, v_changed, v_left, v_right, v_duration, v_delay: LongInt;
begin
  FillChar(v_dependency_left, SizeOf(v_dependency_left), 0);
  FillChar(v_dependency_right, SizeOf(v_dependency_right), 0);
  FillChar(v_invalidation, SizeOf(v_invalidation), 0);
  FillChar(v_visited_pass, SizeOf(v_visited_pass), 0);
  FillChar(v_job_duration, SizeOf(v_job_duration), 0);
  FillChar(v_schedule, SizeOf(v_schedule), 0);
    v_digest := 17;
    v_checkout_id := 0;
    while (v_checkout_id < 24) do begin
      v_node_id := 0;
      while (v_node_id < 1360) do begin
        v_stage := (v_node_id div 16);
        if (v_stage = 0) then begin
          v_dependency_left[v_node_id] := v_node_id;
          v_dependency_right[v_node_id] := v_node_id;
        end else begin
          v_parent_base := ((v_stage - 1) * 16);
          v_stripe := (((v_node_id * 31) + (v_checkout_id * 17)) mod 16);
          v_dependency_left[v_node_id] := (v_parent_base + v_stripe);
          v_dependency_right[v_node_id] := (v_parent_base + (((v_stripe + 1) + (v_stage mod 11)) mod 16));
        end;
        v_invalidation[v_node_id] := 0;
        v_visited_pass[v_node_id] := 0;
        v_schedule[v_node_id] := 0;
        v_job_duration[v_node_id] := (1 + ((((v_node_id * 47) + (v_checkout_id * 31)) + (v_stage * 17)) mod 59));
        v_node_id := (v_node_id + 1);
      end;
      v_update := 0;
      while (v_update < 4) do begin
        v_leaf := ((((v_checkout_id * 31) + (v_update * 47)) + (v_update div 7)) mod 16);
        v_invalidation[v_leaf] := (v_update + 1);
        v_lower := (16 + (((v_checkout_id * 71) + (v_update * 13)) mod 640));
        v_invalidation[v_lower] := (v_update + 1);
        v_wave := 0;
        v_changed := 1;
        while (v_changed > 0) do begin
          v_changed := 0;
          v_node_id := 1360;
          while (v_node_id > 16) do begin
            v_node_id := (v_node_id - 1);
            if (v_invalidation[v_node_id] < (v_update + 1)) then begin
              v_left := v_dependency_left[v_node_id];
              v_right := v_dependency_right[v_node_id];
              if ((v_invalidation[v_left] = (v_update + 1)) or (v_invalidation[v_right] = (v_update + 1))) then begin
                v_invalidation[v_node_id] := (v_update + 1);
                v_visited_pass[v_node_id] := (v_wave + 1);
                v_changed := (v_changed + 1);
              end;
            end;
          end;
          v_wave := (v_wave + 1);
        end;
        v_node_id := 0;
        v_duration := 0;
        while (v_node_id < 1360) do begin
          if (v_invalidation[v_node_id] = (v_update + 1)) then begin
            v_delay := 0;
            if (v_node_id >= 16) then begin
              v_left := v_dependency_left[v_node_id];
              v_right := v_dependency_right[v_node_id];
              if (v_invalidation[v_left] = (v_update + 1)) then begin
                v_delay := v_schedule[v_left];
              end;
              if ((v_invalidation[v_right] = (v_update + 1)) and (v_schedule[v_right] > v_delay)) then begin
                v_delay := v_schedule[v_right];
              end;
            end;
            v_duration := (v_delay + v_job_duration[v_node_id]);
            v_schedule[v_node_id] := v_duration;
            v_digest := v_mix(v_digest, ((17 * v_duration) + v_visited_pass[v_node_id]));
            v_visited_pass[v_node_id] := 0;
          end;
          v_node_id := (v_node_id + 1);
        end;
        v_digest := v_mix(v_digest, v_wave);
        v_update := (v_update + 1);
      end;
      v_checkout_id := (v_checkout_id + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
