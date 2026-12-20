library BenchmarkApp;

{$mode objfpc}

var
  v_optimal: array[0..511] of LongInt;
  v_next_cost: array[0..511] of LongInt;
  v_merged_map: array[0..511] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_project, v_subset, v_worker, v_skills, v_charge, v_stride, v_added, v_merged, v_quote, v_bit, v_bigger: LongInt;
begin
  FillChar(v_optimal, SizeOf(v_optimal), 0);
  FillChar(v_next_cost, SizeOf(v_next_cost), 0);
  FillChar(v_merged_map, SizeOf(v_merged_map), 0);
    v_digest := 17;
    v_project := 0;
    while (v_project < 48) do begin
      v_subset := 0;
      while (v_subset < 512) do begin
        v_optimal[v_subset] := 20000;
        v_subset := (v_subset + 1);
      end;
      v_optimal[0] := 0;
      v_worker := 0;
      while (v_worker < 57) do begin
        v_skills := ((((v_worker * 53) + (v_project * 31)) + ((v_worker div 11) * 173)) mod 512);
        v_charge := (31 + ((((v_worker * 71) + (v_project * 13)) + ((v_worker div 5) * 19)) mod 877));
        v_subset := 0;
        while (v_subset < 512) do begin
          v_next_cost[v_subset] := v_optimal[v_subset];
          v_subset := (v_subset + 1);
        end;
        v_merged_map[0] := v_skills;
        v_stride := 1;
        while (v_stride < 512) do begin
          v_added := 0;
          if (((v_skills div v_stride) mod 2) = 0) then begin
            v_added := v_stride;
          end;
          v_subset := 0;
          while (v_subset < v_stride) do begin
            v_merged_map[(v_subset + v_stride)] := (v_merged_map[v_subset] + v_added);
            v_subset := (v_subset + 1);
          end;
          v_stride := (v_stride * 2);
        end;
        v_subset := 0;
        while (v_subset < 512) do begin
          v_merged := v_merged_map[v_subset];
          v_quote := (v_optimal[v_subset] + v_charge);
          if (v_quote < v_next_cost[v_merged]) then begin
            v_next_cost[v_merged] := v_quote;
          end;
          v_subset := (v_subset + 1);
        end;
        v_subset := 0;
        while (v_subset < 512) do begin
          v_optimal[v_subset] := v_next_cost[v_subset];
          v_subset := (v_subset + 1);
        end;
        v_worker := (v_worker + 1);
      end;
      v_bit := 1;
      while (v_bit < 512) do begin
        v_subset := 0;
        while (v_subset < 512) do begin
          if (((v_subset div v_bit) mod 2) = 0) then begin
            v_bigger := (v_subset + v_bit);
            if (v_optimal[v_bigger] < v_optimal[v_subset]) then begin
              v_optimal[v_subset] := v_optimal[v_bigger];
            end;
          end;
          v_subset := (v_subset + 1);
        end;
        v_bit := (v_bit * 2);
      end;
      v_subset := 0;
      while (v_subset < 512) do begin
        v_digest := v_mix(v_digest, v_optimal[v_subset]);
        v_subset := (v_subset + 1);
      end;
      v_project := (v_project + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
