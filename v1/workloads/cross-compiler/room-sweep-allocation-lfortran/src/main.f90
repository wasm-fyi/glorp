program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Assigns rooms to recurring meeting intervals using start-time buckets and a binary heap of release times.

  integer function benchmark() result(result_value)
    integer :: active_heap(0:2047)
    integer :: start_heads(0:719)
    integer :: event_links(0:2047)
    integer :: release_times(0:2047)
    integer :: digest, day, minute, event_id, start, used, peak, removing, replacement, slot, fixing, child, release, parent
    digest = 17
    day = 0
    do while (day < 24)
      minute = 0
      do while (minute < 720)
        start_heads(minute) = 0
        minute = (minute + 1)
      end do
      event_id = 1
      do while (event_id < 2048)
        start = mod(((event_id * 101) + ((mod(event_id, 17) * day) * 13)), 720)
        if (mod(event_id, 5) < 2) then
          start = (220 + mod(event_id, 96))
        end if
        event_links(event_id) = start_heads(start)
        start_heads(start) = event_id
        release_times(event_id) = ((start + 5) + mod(((event_id * 19) + (day * 11)), 125))
        event_id = (event_id + 1)
      end do
      used = 0
      peak = 0
      minute = 0
      do while (minute < 720)
        removing = 1
        do while (removing > 0)
          if (used == 0) then
            removing = 0
          else if (active_heap(0) > minute) then
            removing = 0
          else
            used = (used - 1)
            replacement = active_heap(used)
            slot = 0
            fixing = 1
            do while (fixing > 0)
              child = ((2 * slot) + 1)
              if (child >= used) then
                fixing = 0
              else
                if ((child + 1) < used) then
                  if (active_heap((child + 1)) < active_heap(child)) then
                    child = (child + 1)
                  end if
                end if
                if (active_heap(child) >= replacement) then
                  fixing = 0
                else
                  active_heap(slot) = active_heap(child)
                  slot = child
                end if
              end if
            end do
            active_heap(slot) = replacement
          end if
        end do
        event_id = start_heads(minute)
        do while (event_id > 0)
          release = release_times(event_id)
          slot = used
          fixing = 1
          do while ((slot > 0) .and. (fixing > 0))
            parent = ((slot - 1) / 2)
            if (active_heap(parent) <= release) then
              fixing = 0
            else
              active_heap(slot) = active_heap(parent)
              slot = parent
            end if
          end do
          active_heap(slot) = release
          used = (used + 1)
          if (used > peak) then
            peak = used
          end if
          event_id = event_links(event_id)
        end do
        digest = mix(digest, used)
        minute = (minute + 1)
      end do
      digest = mix(digest, peak)
      day = (day + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
