library BenchmarkApp;

{$mode objfpc}

var
  v_received: array[0..4095] of LongInt;
  v_payload_bytes: array[0..4095] of LongInt;
  v_burst_order: array[0..255] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_stream_id, v_pos, v_item, v_delivered, v_duplicates, v_fragment, v_base, v_size, v_local_pos, v_open_stream, v_flushed: LongInt;
begin
  FillChar(v_received, SizeOf(v_received), 0);
  FillChar(v_payload_bytes, SizeOf(v_payload_bytes), 0);
  FillChar(v_burst_order, SizeOf(v_burst_order), 0);
    v_digest := 17;
    v_stream_id := 0;
    while (v_stream_id < 32) do begin
      v_pos := 0;
      while (v_pos < 4096) do begin
        v_received[v_pos] := 0;
        v_payload_bytes[v_pos] := 0;
        v_pos := (v_pos + 1);
      end;
      v_item := 0;
      while (v_item < 256) do begin
        v_burst_order[v_item] := (((73 * v_item) + (v_stream_id * 31)) mod 256);
        v_item := (v_item + 1);
      end;
      v_item := 0;
      v_delivered := 0;
      v_duplicates := 0;
      while (v_item < 256) do begin
        v_fragment := v_burst_order[v_item];
        v_base := (v_fragment * 16);
        v_size := (16 + (((v_fragment * 17) + (v_stream_id * 13)) mod 27));
        if ((v_base + v_size) > 4096) then begin
          v_size := (4096 - v_base);
        end;
        v_local_pos := 0;
        while (v_local_pos < v_size) do begin
          v_pos := (v_base + v_local_pos);
          if (v_received[v_pos] = 1) then begin
            v_duplicates := (v_duplicates + 1);
          end else begin
            v_received[v_pos] := 1;
            v_payload_bytes[v_pos] := ((((v_pos * 193) + ((v_pos div 19) * 173)) + (v_stream_id * 13)) mod 251);
          end;
          v_local_pos := (v_local_pos + 1);
        end;
        v_open_stream := 1;
        v_flushed := 0;
        while ((v_delivered < 4096) and (v_open_stream > 0)) do begin
          if (v_received[v_delivered] = 1) then begin
            v_digest := v_mix(v_digest, v_payload_bytes[v_delivered]);
            v_delivered := (v_delivered + 1);
            v_flushed := (v_flushed + 1);
          end else begin
            v_open_stream := 0;
          end;
        end;
        v_digest := v_mix(v_digest, v_flushed);
        v_item := (v_item + 1);
      end;
      v_digest := v_mix(v_digest, v_delivered);
      v_digest := v_mix(v_digest, v_duplicates);
      v_stream_id := (v_stream_id + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
