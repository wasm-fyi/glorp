program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Resolves render-pass prerequisites into execution order and computes the resource graph critical path.

  integer function benchmark() result(result_value)
    integer :: consumers(0:3071)
    integer :: edge_next(0:3071)
    integer :: head_out(0:1023)
    integer :: indegree(0:1023)
    integer :: earliest(0:1023)
    integer :: durations(0:1023)
    integer :: pending(0:1023)
    integer :: digest, scene, pass_id, edge, count, j, producer, read_index, write_index, finish, consumer
    digest = 17
    scene = 0
    do while (scene < 32)
      pass_id = 0
      do while (pass_id < 1024)
        head_out(pass_id) = 0
        indegree(pass_id) = 0
        earliest(pass_id) = 0
        durations(pass_id) = (1 + mod((((pass_id * 19) + ((pass_id / 17) * 31)) + (scene * 13)), 57))
        pass_id = (pass_id + 1)
      end do
      edge = 0
      pass_id = 1
      do while (pass_id < 1024)
        count = (1 + mod(((pass_id * 31) + (scene * 11)), 3))
        j = 0
        do while (j < count)
          producer = mod((((pass_id * (19 + j)) + (scene * (13 + (j * 19)))) + ((pass_id / 31) * 11)), pass_id)
          consumers(edge) = pass_id
          edge_next(edge) = head_out(producer)
          head_out(producer) = (edge + 1)
          indegree(pass_id) = (indegree(pass_id) + 1)
          edge = (edge + 1)
          j = (j + 1)
        end do
        pass_id = (pass_id + 1)
      end do
      read_index = 0
      write_index = 1
      pending(0) = 0
      do while (read_index < write_index)
        pass_id = pending(read_index)
        edge = head_out(pass_id)
        finish = (earliest(pass_id) + durations(pass_id))
        do while (edge > 0)
          consumer = consumers((edge - 1))
          if (finish > earliest(consumer)) then
            earliest(consumer) = finish
          end if
          indegree(consumer) = (indegree(consumer) - 1)
          if (indegree(consumer) == 0) then
            pending(write_index) = consumer
            write_index = (write_index + 1)
          end if
          edge = edge_next((edge - 1))
        end do
        read_index = (read_index + 1)
      end do
      pass_id = 0
      do while (pass_id < 1024)
        digest = mix(digest, earliest(pass_id))
        pass_id = (pass_id + 1)
      end do
      digest = mix(digest, write_index)
      scene = (scene + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
