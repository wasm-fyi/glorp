library BenchmarkApp;

{$mode objfpc}

var
  v_trans: array[0..24575] of LongInt;
  v_links: array[0..3071] of LongInt;
  v_lengths: array[0..3071] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_document, v_i, v_used, v_last, v_pos, v_symbol, v_fresh, v_cursor, v_updating, v_edge, v_target, v_copy, v_query_id, v_origin, v_size, v_state, v_matched: LongInt;
begin
  FillChar(v_trans, SizeOf(v_trans), 0);
  FillChar(v_links, SizeOf(v_links), 0);
  FillChar(v_lengths, SizeOf(v_lengths), 0);
    v_digest := 17;
    v_document := 0;
    while (v_document < 26) do begin
      v_i := 0;
      while (v_i < 24576) do begin
        v_trans[v_i] := 0;
        v_i := (v_i + 1);
      end;
      v_links[1] := 0;
      v_lengths[1] := 0;
      v_used := 2;
      v_last := 1;
      v_pos := 0;
      while (v_pos < 1440) do begin
        v_symbol := ((((v_pos * 31) + ((v_pos div 13) * 19)) + (v_document * (v_pos mod 37))) mod 8);
        v_fresh := v_used;
        v_used := (v_used + 1);
        v_lengths[v_fresh] := (v_lengths[v_last] + 1);
        v_cursor := v_last;
        v_updating := 1;
        while ((v_cursor > 0) and (v_updating > 0)) do begin
          v_edge := ((8 * v_cursor) + v_symbol);
          if (v_trans[v_edge] = 0) then begin
            v_trans[v_edge] := v_fresh;
            v_cursor := v_links[v_cursor];
          end else begin
            v_updating := 0;
          end;
        end;
        if (v_cursor = 0) then begin
          v_links[v_fresh] := 1;
        end else begin
          v_target := v_trans[((8 * v_cursor) + v_symbol)];
          if ((v_lengths[v_cursor] + 1) = v_lengths[v_target]) then begin
            v_links[v_fresh] := v_target;
          end else begin
            v_copy := v_used;
            v_used := (v_used + 1);
            v_lengths[v_copy] := (v_lengths[v_cursor] + 1);
            v_links[v_copy] := v_links[v_target];
            v_i := 0;
            while (v_i < 8) do begin
              v_trans[((8 * v_copy) + v_i)] := v_trans[((8 * v_target) + v_i)];
              v_i := (v_i + 1);
            end;
            v_updating := 1;
            while ((v_cursor > 0) and (v_updating > 0)) do begin
              v_edge := ((8 * v_cursor) + v_symbol);
              if (v_trans[v_edge] = v_target) then begin
                v_trans[v_edge] := v_copy;
                v_cursor := v_links[v_cursor];
              end else begin
                v_updating := 0;
              end;
            end;
            v_links[v_target] := v_copy;
            v_links[v_fresh] := v_copy;
          end;
        end;
        v_last := v_fresh;
        v_pos := (v_pos + 1);
      end;
      v_query_id := 0;
      while (v_query_id < 512) do begin
        v_origin := (((v_query_id * 71) + (v_document * 29)) mod 1384);
        v_size := (3 + (((v_query_id * 31) + (v_document * 21)) mod 53));
        v_state := 1;
        v_matched := 0;
        while ((v_matched < v_size) and (v_state > 0)) do begin
          v_pos := (v_origin + v_matched);
          v_symbol := ((((v_pos * 31) + ((v_pos div 13) * 19)) + (v_document * (v_pos mod 37))) mod 8);
          if (((v_query_id mod 3) = 0) and (v_matched = (v_size div 2))) then begin
            v_symbol := ((v_symbol + 3) mod 8);
          end;
          v_state := v_trans[((8 * v_state) + v_symbol)];
          if (v_state > 0) then begin
            v_matched := (v_matched + 1);
          end;
        end;
        v_digest := v_mix(v_digest, v_matched);
        v_query_id := (v_query_id + 1);
      end;
      v_document := (v_document + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
