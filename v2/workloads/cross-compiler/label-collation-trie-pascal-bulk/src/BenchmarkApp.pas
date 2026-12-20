library BenchmarkApp;

{$mode objfpc}

var
  v_children: array[0..131071] of LongInt;
  v_counts: array[0..8191] of LongInt;
  v_letters: array[0..14] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_depot, v_pos, v_item, v_next_node, v_length, v_symbol, v_node_id, v_edge, v_child: LongInt;
begin
  FillChar(v_children, SizeOf(v_children), 0);
  FillChar(v_counts, SizeOf(v_counts), 0);
  FillChar(v_letters, SizeOf(v_letters), 0);
    v_digest := 17;
    v_depot := 0;
    while (v_depot < 12) do begin
      v_pos := 0;
      while (v_pos < 131072) do begin
        v_children[v_pos] := 0;
        v_pos := (v_pos + 1);
      end;
      v_item := 0;
      v_next_node := 1;
      while (v_item < 512) do begin
        v_length := (5 + (((v_item * 17) + v_depot) mod 8));
        v_pos := 0;
        while (v_pos < v_length) do begin
          v_symbol := ((((((v_item div 11) * (v_pos + 7)) * 13) + (v_item * (19 + v_pos))) + (v_depot * 5)) mod 16);
          if (v_pos < 3) then begin
            v_symbol := ((((v_item div 19) * (v_pos + 7)) + (v_depot * 3)) mod 16);
          end;
          v_letters[v_pos] := v_symbol;
          v_pos := (v_pos + 1);
        end;
        v_node_id := 0;
        v_pos := 0;
        while (v_pos < v_length) do begin
          v_edge := ((v_node_id * 16) + v_letters[v_pos]);
          v_child := v_children[v_edge];
          if (v_child = 0) then begin
            v_child := v_next_node;
            v_next_node := (v_next_node + 1);
            v_children[v_edge] := v_child;
            v_counts[v_child] := 0;
          end;
          v_counts[v_child] := (v_counts[v_child] + 1);
          v_node_id := v_child;
          v_pos := (v_pos + 1);
        end;
        v_node_id := 0;
        v_pos := 0;
        while (v_pos < (v_length - 2)) do begin
          v_node_id := v_children[((v_node_id * 16) + v_letters[v_pos])];
          v_digest := v_mix(v_digest, v_counts[v_node_id]);
          v_pos := (v_pos + 1);
        end;
        v_item := (v_item + 1);
      end;
      v_digest := v_mix(v_digest, v_next_node);
      v_depot := (v_depot + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
