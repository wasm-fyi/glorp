program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Buckets archived file extents by tape and wraps contiguous requests into bounded restore reads.

  integer function benchmark() result(result_value)
    integer :: bucket_head(0:95)
    integer :: chain_next(0:5119)
    integer :: extent_start(0:5119)
    integer :: extent_blocks(0:5119)
    integer :: digest, manifest, tape, request, pending, sorted, previous, cursor, insert, seek, blocks, reads, left, right, start, end
    digest = 17
    manifest = 0
    do while (manifest < 24)
      tape = 0
      do while (tape < 96)
        bucket_head(tape) = 0
        tape = (tape + 1)
      end do
      request = 0
      do while (request < 5120)
        tape = mod((((request * 17) + ((request / 73) * 29)) + (manifest * 13)), 96)
        extent_start(request) = mod((((request * 31) + ((request / 5) * 17)) + (manifest * 47)), 8200)
        extent_blocks(request) = (1 + mod(((request * 13) + (manifest * 11)), 192))
        chain_next(request) = bucket_head(tape)
        bucket_head(tape) = (request + 1)
        request = (request + 1)
      end do
      tape = 0
      do while (tape < 96)
        pending = bucket_head(tape)
        sorted = 0
        do while (pending > 0)
          request = (pending - 1)
          pending = chain_next(request)
          previous = 0
          cursor = sorted
          insert = 1
          do while ((cursor > 0) .and. (insert > 0))
            if (extent_start((cursor - 1)) > extent_start(request)) then
              insert = 0
            else
              previous = cursor
              cursor = chain_next((cursor - 1))
            end if
          end do
          chain_next(request) = cursor
          if (previous == 0) then
            sorted = (request + 1)
          else
            chain_next((previous - 1)) = (request + 1)
          end if
        end do
        seek = 0
        blocks = 0
        reads = 0
        left = 0
        right = 0
        cursor = sorted
        do while (cursor > 0)
          start = extent_start((cursor - 1))
          end = (start + extent_blocks((cursor - 1)))
          if ((reads == 0) .or. (start > (right + 31)) .or. ((end - left) > 528)) then
            if (reads > 0) then
              blocks = ((blocks + right) - left)
            end if
            if (start > right) then
              seek = ((seek + start) - right)
            end if
            left = start
            right = end
            reads = (reads + 1)
          else if (end > right) then
            right = end
          end if
          cursor = chain_next((cursor - 1))
        end do
        if (reads > 0) then
          blocks = ((blocks + right) - left)
        end if
        digest = mix(digest, seek)
        digest = mix(digest, blocks)
        digest = mix(digest, reads)
        tape = (tape + 1)
      end do
      manifest = (manifest + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
