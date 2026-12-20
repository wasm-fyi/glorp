library BenchmarkApp;

{$mode objfpc}

var
  v_keys: array[0..3071] of LongInt;
  v_clocks: array[0..3071] of LongInt;
  v_entries: array[0..3071] of LongInt;
  v_heads: array[0..2] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_shard, v_replica, v_key, v_index, v_offset, v_pending, v_cursor, v_winning_clock, v_winning_value, v_reading: LongInt;
begin
  FillChar(v_keys, SizeOf(v_keys), 0);
  FillChar(v_clocks, SizeOf(v_clocks), 0);
  FillChar(v_entries, SizeOf(v_entries), 0);
  FillChar(v_heads, SizeOf(v_heads), 0);
    v_digest := 17;
    v_shard := 0;
    while (v_shard < 32) do begin
      v_replica := 0;
      while (v_replica < 3) do begin
        v_heads[v_replica] := 0;
        v_key := 0;
        v_index := 0;
        while (v_index < 1024) do begin
          v_key := (v_key + ((((v_index * 29) + (v_shard * 13)) + (v_replica * 7)) mod 4));
          v_offset := ((v_replica * 1024) + v_index);
          v_keys[v_offset] := v_key;
          v_clocks[v_offset] := (1 + (((((v_key * 17) + (v_index * 37)) + (v_shard * 13)) + (v_replica * 23)) mod 213));
          v_entries[v_offset] := ((((v_key * 13) + (v_index * 19)) + (v_replica * 31)) mod 107);
          if ((((v_key + (v_replica * 7)) + v_index) mod 11) = 0) then begin
            v_entries[v_offset] := 0;
          end;
          v_index := (v_index + 1);
        end;
        v_replica := (v_replica + 1);
      end;
      v_pending := 1;
      while (v_pending > 0) do begin
        v_key := 8192;
        v_replica := 0;
        while (v_replica < 3) do begin
          v_cursor := v_heads[v_replica];
          if (v_cursor < 1024) then begin
            v_offset := ((v_replica * 1024) + v_cursor);
            if (v_keys[v_offset] < v_key) then begin
              v_key := v_keys[v_offset];
            end;
          end;
          v_replica := (v_replica + 1);
        end;
        if (v_key = 8192) then begin
          v_pending := 0;
        end else begin
          v_winning_clock := 0;
          v_winning_value := 0;
          v_replica := 0;
          while (v_replica < 3) do begin
            v_cursor := v_heads[v_replica];
            v_reading := 1;
            while ((v_cursor < 1024) and (v_reading > 0)) do begin
              v_offset := ((v_replica * 1024) + v_cursor);
              if (v_keys[v_offset] = v_key) then begin
                if (v_clocks[v_offset] >= v_winning_clock) then begin
                  v_winning_clock := v_clocks[v_offset];
                  v_winning_value := v_entries[v_offset];
                end;
                v_cursor := (v_cursor + 1);
              end else begin
                v_reading := 0;
              end;
            end;
            v_heads[v_replica] := v_cursor;
            v_replica := (v_replica + 1);
          end;
          if (v_winning_value > 0) then begin
            v_digest := v_mix(v_digest, v_key);
            v_digest := v_mix(v_digest, ((v_winning_clock * 113) + v_winning_value));
          end;
        end;
      end;
      v_digest := v_mix(v_digest, v_shard);
      v_shard := (v_shard + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
