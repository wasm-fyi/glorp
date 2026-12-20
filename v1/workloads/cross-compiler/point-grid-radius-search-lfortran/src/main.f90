program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Uses a bucketed planar index to answer density and nearest-distance queries for survey point clouds.

  integer function benchmark() result(result_value)
    integer :: buckets(0:255)
    integer :: next_point(0:2048)
    integer :: point_x(0:2048)
    integer :: point_y(0:2048)
    integer :: digest, survey, slot, entity_id, x, y, request, radius, cutoff, closest, count, low_y, high_y, low_x, high_x, box_y, box_x, dx, dy, distance
    digest = 17
    survey = 0
    do while (survey < 28)
      slot = 0
      do while (slot < 256)
        buckets(slot) = 0
        slot = (slot + 1)
      end do
      entity_id = 1
      do while (entity_id <= 2048)
        x = mod((((entity_id * 109) + (((entity_id / 37) * survey) * 43)) + (survey * 71)), 1024)
        y = mod((((entity_id * 157) + ((entity_id / 19) * 31)) + (survey * 37)), 1024)
        slot = (((y / 64) * 16) + (x / 64))
        point_x(entity_id) = x
        point_y(entity_id) = y
        next_point(entity_id) = buckets(slot)
        buckets(slot) = entity_id
        entity_id = (entity_id + 1)
      end do
      request = 0
      do while (request < 160)
        x = mod((((request * 71) + (((request / 11) * survey) * 37)) + (survey * 17)), 1024)
        y = mod((((request * 193) + ((request / 17) * 47)) + (survey * 53)), 1024)
        radius = (14 + mod(((request * 13) + (survey * 17)), 119))
        cutoff = (radius * radius)
        closest = (cutoff + 1)
        count = 0
        low_y = 0
        high_y = 15
        low_x = 0
        high_x = 15
        if (x >= radius) then
          low_x = ((x - radius) / 64)
        end if
        if (y >= radius) then
          low_y = ((y - radius) / 64)
        end if
        if ((x + radius) < 1024) then
          high_x = ((x + radius) / 64)
        end if
        if ((y + radius) < 1024) then
          high_y = ((y + radius) / 64)
        end if
        box_y = low_y
        do while (box_y <= high_y)
          box_x = low_x
          do while (box_x <= high_x)
            entity_id = buckets(((16 * box_y) + box_x))
            do while (entity_id > 0)
              dx = (x - point_x(entity_id))
              dy = (y - point_y(entity_id))
              distance = ((dx * dx) + (dy * dy))
              if (distance <= cutoff) then
                count = (count + 1)
                if (distance < closest) then
                  closest = distance
                end if
              end if
              entity_id = next_point(entity_id)
            end do
            box_x = (box_x + 1)
          end do
          box_y = (box_y + 1)
        end do
        digest = mix(digest, count)
        digest = mix(digest, closest)
        request = (request + 1)
      end do
      survey = (survey + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
