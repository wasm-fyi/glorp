library BenchmarkApp;

{$mode objfpc}

var
  v_token_stream: array[0..8191] of LongInt;
  v_costs: array[0..127] of LongInt;
  v_leaves: array[0..127] of LongInt;
  v_multiplier: array[0..127] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_plant, v_used, v_batch, v_layers, v_level, v_count, v_pos, v_depth, v_most_nested, v_total_cost, v_total_leaves, v_token, v_product: LongInt;
begin
  FillChar(v_token_stream, SizeOf(v_token_stream), 0);
  FillChar(v_costs, SizeOf(v_costs), 0);
  FillChar(v_leaves, SizeOf(v_leaves), 0);
  FillChar(v_multiplier, SizeOf(v_multiplier), 0);
    v_digest := 17;
    v_plant := 0;
    while (v_plant < 30) do begin
      v_used := 0;
      v_batch := 0;
      while (v_batch < 128) do begin
        v_layers := (1 + (((v_batch * 37) + (v_plant * 13)) mod 9));
        v_level := 0;
        while (v_level < v_layers) do begin
          v_count := (1 + ((((v_batch * 7) + (v_level * 17)) + (v_plant * 13)) mod 3));
          v_token_stream[v_used] := (1000 + v_count);
          v_token_stream[(v_used + 1)] := (13 + ((((v_batch * 19) + (v_level * 31)) + (v_plant * 43)) mod 113));
          v_used := (v_used + 2);
          v_level := (v_level + 1);
        end;
        v_level := v_layers;
        while (v_level > 0) do begin
          v_level := (v_level - 1);
          v_token_stream[v_used] := (21 + ((((v_batch * 17) + (v_level * 13)) + (v_plant * 37)) mod 107));
          v_token_stream[(v_used + 1)] := 0;
          v_used := (v_used + 2);
        end;
        v_batch := (v_batch + 1);
      end;
      v_pos := 0;
      v_depth := 0;
      v_most_nested := 0;
      v_total_cost := 0;
      v_total_leaves := 0;
      while (v_pos < v_used) do begin
        v_token := v_token_stream[v_pos];
        if (v_token >= 1000) then begin
          v_costs[v_depth] := 0;
          v_leaves[v_depth] := 0;
          v_multiplier[v_depth] := (v_token - 1000);
          v_depth := (v_depth + 1);
          if (v_depth > v_most_nested) then begin
            v_most_nested := v_depth;
          end;
        end else if (v_token = 0) then begin
          v_depth := (v_depth - 1);
          v_product := (v_costs[v_depth] * v_multiplier[v_depth]);
          v_count := (v_leaves[v_depth] * v_multiplier[v_depth]);
          if (v_depth = 0) then begin
            v_total_cost := (v_total_cost + v_product);
            v_total_leaves := (v_total_leaves + v_count);
            v_digest := v_mix(v_digest, v_product);
            v_digest := v_mix(v_digest, v_count);
          end else begin
            v_costs[(v_depth - 1)] := (v_costs[(v_depth - 1)] + v_product);
            v_leaves[(v_depth - 1)] := (v_leaves[(v_depth - 1)] + v_count);
          end;
        end else begin
          v_costs[(v_depth - 1)] := (v_costs[(v_depth - 1)] + v_token);
          v_leaves[(v_depth - 1)] := (v_leaves[(v_depth - 1)] + 1);
        end;
        v_pos := (v_pos + 1);
      end;
      v_digest := v_mix(v_digest, (v_total_cost mod 16777213));
      v_digest := v_mix(v_digest, v_total_leaves);
      v_digest := v_mix(v_digest, v_most_nested);
      v_plant := (v_plant + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
