PARENT: list[int] = [0] * 64
LX: list[int] = [0] * 64
LY: list[int] = [0] * 64
LROT: list[int] = [0] * 64
WX: list[int] = [0] * 64
WY: list[int] = [0] * 64
WROT: list[int] = [0] * 64


def benchmark() -> int:
    # 64-node entity scene tree in topological order (parent[i] < i)
    # 2D integer transforms: local (lx, ly, lrot in 0..3 quarter-turns), world (wx, wy, wrot)
    n: int = 64
    parent: list[int] = PARENT
    lx: list[int] = LX
    ly: list[int] = LY
    lrot: list[int] = LROT
    wx: list[int] = WX
    wy: list[int] = WY
    wrot: list[int] = WROT
    seed: int = 9277
    parent[0] = -1
    i: int = 1
    while i < n:
        seed = ((seed & 0xFFFFF) * 1665 + 10139) & 0xFFFFF
        parent[i] = (seed >> 8) % i
        lx[i] = ((seed >> 8) & 63) - 32
        ly[i] = ((seed >> 3) & 63) - 32
        lrot[i] = (seed >> 11) & 3
        i = i + 1
    lx[0] = 10
    ly[0] = -5
    lrot[0] = 0
    checksum: int = 0
    frame: int = 0
    while frame < 160:
        # Animate a subset of local transforms each frame
        k: int = frame & 7
        lx[k] = lx[k] + 2
        ly[k] = ly[k] - 1
        lrot[k] = (lrot[k] + 1) & 3
        # Topological propagation root -> leaves
        wx[0] = lx[0]
        wy[0] = ly[0]
        wrot[0] = lrot[0]
        i = 1
        while i < n:
            p: int = parent[i]
            pr: int = wrot[p]
            dx: int = lx[i]
            dy: int = ly[i]
            rx: int = dx
            ry: int = dy
            if pr == 1:
                rx = -dy
                ry = dx
            elif pr == 2:
                rx = -dx
                ry = -dy
            elif pr == 3:
                rx = dy
                ry = -dx
            wx[i] = wx[p] + rx
            wy[i] = wy[p] + ry
            wrot[i] = (pr + lrot[i]) & 3
            i = i + 1
        leaf_sum: int = 0
        i = n - 16
        while i < n:
            leaf_sum = leaf_sum + wx[i] * 3 + wy[i] * 5 + wrot[i]
            i = i + 1
        checksum = (checksum * 23 + ((leaf_sum + 1048576) % 16777213)) % 16777213
        frame = frame + 1
    return checksum & 0x7FFFFFFF
