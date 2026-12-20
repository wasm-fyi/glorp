program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Builds a static bounding-volume tree and enumerates candidate occluders for fixed-point visibility rays.

  integer function benchmark() result(result_value)
    integer :: min_x(0:511)
    integer :: max_x(0:511)
    integer :: min_y(0:511)
    integer :: max_y(0:511)
    integer :: pending(0:511)
    integer :: digest, scene, item, sector_x, sector_y, x, y, node_id, left, right, ray_id, slope, hits, hit_ids, depth, start_x, stop_x, at_start, at_stop, bottom, top
    digest = 17
    scene = 0
    do while (scene < 26)
      item = 0
      do while (item < 256)
        sector_x = mod((item / 16), 4)
        sector_y = mod((item / 64), 4)
        x = ((sector_x * 128) + mod(((item * 97) + (scene * 71)), 113))
        y = ((sector_y * 128) + mod(((item * 71) + (scene * 97)), 113))
        min_x((256 + item)) = x
        min_y((256 + item)) = y
        max_x((256 + item)) = ((x + 4) + mod(((item * 43) + (scene * 17)), 29))
        max_y((256 + item)) = ((y + 4) + mod(((item * 37) + (scene * 23)), 25))
        item = (item + 1)
      end do
      node_id = 255
      do while (node_id > 0)
        left = (2 * node_id)
        right = (left + 1)
        min_x(node_id) = min_x(left)
        min_y(node_id) = min_y(left)
        max_x(node_id) = max_x(left)
        max_y(node_id) = max_y(left)
        if (min_x(right) < min_x(node_id)) then
          min_x(node_id) = min_x(right)
        end if
        if (min_y(right) < min_y(node_id)) then
          min_y(node_id) = min_y(right)
        end if
        if (max_x(right) > max_x(node_id)) then
          max_x(node_id) = max_x(right)
        end if
        if (max_y(right) > max_y(node_id)) then
          max_y(node_id) = max_y(right)
        end if
        node_id = (node_id - 1)
      end do
      ray_id = 0
      do while (ray_id < 320)
        x = mod(((ray_id * 29) + (scene * 47)), 99)
        y = mod((((ray_id * 31) + (scene * 67)) + ((ray_id / 17) * 13)), 512)
        slope = (mod(((ray_id * 53) + (scene * 23)), 145) - 72)
        hits = 0
        hit_ids = 0
        pending(0) = 1
        depth = 1
        do while (depth > 0)
          depth = (depth - 1)
          node_id = pending(depth)
          start_x = min_x(node_id)
          stop_x = max_x(node_id)
          if (x > start_x) then
            start_x = x
          end if
          if (start_x <= stop_x) then
            at_start = ((64 * y) + (slope * (start_x - x)))
            at_stop = ((64 * y) + (slope * (stop_x - x)))
            bottom = at_start
            top = at_stop
            if (at_start > at_stop) then
              bottom = at_stop
              top = at_start
            end if
            if ((top >= (64 * min_y(node_id))) .and. (bottom <= (64 * max_y(node_id)))) then
              if (node_id >= 256) then
                hits = (hits + 1)
                hit_ids = ((hit_ids + node_id) - 255)
              else
                pending(depth) = ((2 * node_id) + 1)
                pending((depth + 1)) = (2 * node_id)
                depth = (depth + 2)
              end if
            end if
          end if
        end do
        digest = mix(digest, hits)
        digest = mix(digest, hit_ids)
        ray_id = (ray_id + 1)
      end do
      scene = (scene + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
