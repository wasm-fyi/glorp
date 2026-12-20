library BenchmarkApp;

{$mode objfpc}

var
  v_edge: array[0..16383] of LongInt;
  v_fail: array[0..1023] of LongInt;
  v_output: array[0..1023] of LongInt;
  v_queue: array[0..1023] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_symbol(v_word: LongInt; v_offset: LongInt; v_dictionary: LongInt): LongInt; forward;
function v_benchmark: LongInt; cdecl; forward;

function v_symbol(v_word: LongInt; v_offset: LongInt; v_dictionary: LongInt): LongInt;
begin
    Exit((((((v_word div (v_offset + 1)) * 37) + ((v_word mod (v_offset + 3)) * 53)) + (v_offset * v_dictionary)) mod 16));
  end;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_dictionary, v_i, v_nodes, v_word, v_length, v_pos, v_state, v_key, v_read, v_written, v_node, v_slot, v_next, v_fallback, v_ch: LongInt;
begin
  FillChar(v_edge, SizeOf(v_edge), 0);
  FillChar(v_fail, SizeOf(v_fail), 0);
  FillChar(v_output, SizeOf(v_output), 0);
  FillChar(v_queue, SizeOf(v_queue), 0);
    v_digest := 17;
    v_dictionary := 0;
    while (v_dictionary < 16) do begin
      v_i := 0;
      while (v_i < 16384) do begin
        v_edge[v_i] := 0;
        v_i := (v_i + 1);
      end;
      v_i := 0;
      while (v_i < 1024) do begin
        v_fail[v_i] := 0;
        v_output[v_i] := 0;
        v_i := (v_i + 1);
      end;
      v_nodes := 1;
      v_word := 0;
      while (v_word < 96) do begin
        v_length := (2 + ((v_word + v_dictionary) mod 8));
        v_pos := 0;
        v_state := 0;
        while (v_pos < v_length) do begin
          v_key := ((v_state * 16) + v_symbol(v_word, v_pos, v_dictionary));
          if (v_edge[v_key] = 0) then begin
            v_edge[v_key] := v_nodes;
            v_nodes := (v_nodes + 1);
          end;
          v_state := v_edge[v_key];
          v_pos := (v_pos + 1);
        end;
        v_output[v_state] := ((v_output[v_state] + v_word) + 1);
        v_word := (v_word + 1);
      end;
      v_read := 0;
      v_written := 0;
      v_i := 0;
      while (v_i < 16) do begin
        if (v_edge[v_i] <> 0) then begin
          v_queue[v_written] := v_edge[v_i];
          v_written := (v_written + 1);
        end;
        v_i := (v_i + 1);
      end;
      while (v_read < v_written) do begin
        v_node := v_queue[v_read];
        v_read := (v_read + 1);
        v_i := 0;
        while (v_i < 16) do begin
          v_slot := ((v_node * 16) + v_i);
          v_next := v_edge[v_slot];
          v_fallback := v_edge[((v_fail[v_node] * 16) + v_i)];
          if (v_next = 0) then begin
            v_edge[v_slot] := v_fallback;
          end else begin
            v_fail[v_next] := v_fallback;
            v_output[v_next] := (v_output[v_next] + v_output[v_fallback]);
            v_queue[v_written] := v_next;
            v_written := (v_written + 1);
          end;
          v_i := (v_i + 1);
        end;
      end;
      v_state := 0;
      v_i := 0;
      while (v_i < 16384) do begin
        v_slot := (v_i mod 29);
        v_word := ((((v_i div 29) * 37) + (v_dictionary * 13)) mod 96);
        v_ch := ((((v_i * 893) + ((v_i div 7) * 71)) div 13) mod 16);
        if (v_slot < (2 + ((v_word + v_dictionary) mod 8))) then begin
          v_ch := v_symbol(v_word, v_slot, v_dictionary);
        end;
        v_state := v_edge[((v_state * 16) + v_ch)];
        v_digest := v_mix(v_digest, v_output[v_state]);
        v_i := (v_i + 1);
      end;
      v_dictionary := (v_dictionary + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
