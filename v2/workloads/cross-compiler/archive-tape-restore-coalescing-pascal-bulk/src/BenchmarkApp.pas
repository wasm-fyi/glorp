library BenchmarkApp;

{$mode objfpc}

var
  v_bucket_head: array[0..95] of LongInt;
  v_chain_next: array[0..5119] of LongInt;
  v_extent_start: array[0..5119] of LongInt;
  v_extent_blocks: array[0..5119] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_manifest, v_tape, v_request, v_pending, v_sorted, v_previous, v_cursor, v_insert, v_seek, v_blocks, v_reads, v_left, v_right, v_start, v_end: LongInt;
begin
  FillChar(v_bucket_head, SizeOf(v_bucket_head), 0);
  FillChar(v_chain_next, SizeOf(v_chain_next), 0);
  FillChar(v_extent_start, SizeOf(v_extent_start), 0);
  FillChar(v_extent_blocks, SizeOf(v_extent_blocks), 0);
    v_digest := 17;
    v_manifest := 0;
    while (v_manifest < 24) do begin
      v_tape := 0;
      while (v_tape < 96) do begin
        v_bucket_head[v_tape] := 0;
        v_tape := (v_tape + 1);
      end;
      v_request := 0;
      while (v_request < 5120) do begin
        v_tape := ((((v_request * 17) + ((v_request div 73) * 29)) + (v_manifest * 13)) mod 96);
        v_extent_start[v_request] := ((((v_request * 31) + ((v_request div 5) * 17)) + (v_manifest * 47)) mod 8200);
        v_extent_blocks[v_request] := (1 + (((v_request * 13) + (v_manifest * 11)) mod 192));
        v_chain_next[v_request] := v_bucket_head[v_tape];
        v_bucket_head[v_tape] := (v_request + 1);
        v_request := (v_request + 1);
      end;
      v_tape := 0;
      while (v_tape < 96) do begin
        v_pending := v_bucket_head[v_tape];
        v_sorted := 0;
        while (v_pending > 0) do begin
          v_request := (v_pending - 1);
          v_pending := v_chain_next[v_request];
          v_previous := 0;
          v_cursor := v_sorted;
          v_insert := 1;
          while ((v_cursor > 0) and (v_insert > 0)) do begin
            if (v_extent_start[(v_cursor - 1)] > v_extent_start[v_request]) then begin
              v_insert := 0;
            end else begin
              v_previous := v_cursor;
              v_cursor := v_chain_next[(v_cursor - 1)];
            end;
          end;
          v_chain_next[v_request] := v_cursor;
          if (v_previous = 0) then begin
            v_sorted := (v_request + 1);
          end else begin
            v_chain_next[(v_previous - 1)] := (v_request + 1);
          end;
        end;
        v_seek := 0;
        v_blocks := 0;
        v_reads := 0;
        v_left := 0;
        v_right := 0;
        v_cursor := v_sorted;
        while (v_cursor > 0) do begin
          v_start := v_extent_start[(v_cursor - 1)];
          v_end := (v_start + v_extent_blocks[(v_cursor - 1)]);
          if ((v_reads = 0) or (v_start > (v_right + 31)) or ((v_end - v_left) > 528)) then begin
            if (v_reads > 0) then begin
              v_blocks := ((v_blocks + v_right) - v_left);
            end;
            if (v_start > v_right) then begin
              v_seek := ((v_seek + v_start) - v_right);
            end;
            v_left := v_start;
            v_right := v_end;
            v_reads := (v_reads + 1);
          end else if (v_end > v_right) then begin
            v_right := v_end;
          end;
          v_cursor := v_chain_next[(v_cursor - 1)];
        end;
        if (v_reads > 0) then begin
          v_blocks := ((v_blocks + v_right) - v_left);
        end;
        v_digest := v_mix(v_digest, v_seek);
        v_digest := v_mix(v_digest, v_blocks);
        v_digest := v_mix(v_digest, v_reads);
        v_tape := (v_tape + 1);
      end;
      v_manifest := (v_manifest + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
