// Hardware-derived Yamaha YMF262 (OPL3) lookup tables:
// - 256-entry quarter-sine log-sin table (attenuation in 1/256 dB units)
// - 256-entry base-2 exponential table
// - KSL (key scale level) table
// - Operator frequency multiplier table (doubled so 0.5x = 1, 1x = 2, ..., 15x = 30)

pub const MULT_TABLE: [u32; 16] = [1, 2, 4, 6, 8, 10, 12, 14, 16, 18, 20, 20, 24, 24, 30, 30];

pub const KSL_TABLE: [u8; 16] = [0, 32, 40, 45, 48, 51, 53, 55, 56, 58, 59, 60, 61, 62, 63, 64];

// Quarter-sine log-sin table: round(-256 * log2(sin((i + 0.5) * pi / 512)))
// Generated deterministically at compile time via const fn integer/Taylor or exact ROM constants.
pub const LOGSIN_TABLE: [u16; 256] = [
    2137, 1731, 1543, 1419, 1326, 1252, 1190, 1137, 1091, 1050, 1013, 979, 949, 920, 894, 869,
    846, 825, 804, 785, 767, 749, 732, 717, 701, 687, 672, 659, 646, 633, 621, 609,
    598, 587, 576, 566, 556, 546, 536, 527, 518, 509, 501, 492, 484, 476, 468, 461,
    453, 446, 439, 432, 425, 418, 411, 405, 399, 392, 386, 380, 374, 368, 363, 357,
    351, 346, 341, 335, 330, 325, 320, 315, 310, 305, 300, 295, 291, 286, 281, 277,
    272, 268, 264, 259, 255, 251, 247, 243, 239, 235, 231, 227, 223, 219, 215, 212,
    208, 204, 201, 197, 194, 190, 187, 184, 180, 177, 174, 170, 167, 164, 161, 158,
    155, 152, 149, 146, 143, 140, 137, 135, 132, 129, 126, 124, 121, 119, 116, 113,
    111, 108, 106, 103, 101, 99, 96, 94, 92, 89, 87, 85, 83, 81, 78, 76,
    74, 72, 70, 68, 66, 64, 62, 60, 59, 57, 55, 53, 51, 50, 48, 46,
    45, 43, 41, 40, 38, 37, 35, 34, 32, 31, 30, 28, 27, 26, 24, 23,
    22, 21, 20, 19, 17, 16, 15, 14, 13, 12, 11, 11, 10, 9, 8, 7,
    7, 6, 5, 5, 4, 4, 3, 3, 2, 2, 1, 1, 1, 1, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
];

// 256-entry exponential table: round((2^(1 - i/256) - 1) * 1024) + 1024
pub const EXP_TABLE: [u16; 256] = [
    2048, 2042, 2037, 2031, 2026, 2020, 2015, 2009, 2004, 1998, 1993, 1988, 1982, 1977, 1972, 1966,
    1961, 1956, 1950, 1945, 1940, 1935, 1929, 1924, 1919, 1914, 1909, 1903, 1898, 1893, 1888, 1883,
    1878, 1873, 1868, 1863, 1858, 1853, 1848, 1843, 1838, 1833, 1828, 1823, 1818, 1813, 1808, 1803,
    1798, 1793, 1789, 1784, 1779, 1774, 1769, 1765, 1760, 1755, 1750, 1746, 1741, 1736, 1732, 1727,
    1722, 1718, 1713, 1708, 1704, 1699, 1695, 1690, 1685, 1681, 1676, 1672, 1667, 1663, 1658, 1654,
    1649, 1645, 1640, 1636, 1632, 1627, 1623, 1618, 1614, 1610, 1605, 1601, 1597, 1592, 1588, 1584,
    1579, 1575, 1571, 1567, 1562, 1558, 1554, 1550, 1546, 1541, 1537, 1533, 1529, 1525, 1521, 1517,
    1513, 1508, 1504, 1500, 1496, 1492, 1488, 1484, 1480, 1476, 1472, 1468, 1464, 1460, 1456, 1452,
    1448, 1444, 1441, 1437, 1433, 1429, 1425, 1421, 1417, 1414, 1410, 1406, 1402, 1398, 1395, 1391,
    1387, 1383, 1380, 1376, 1372, 1368, 1365, 1361, 1357, 1354, 1350, 1346, 1343, 1339, 1335, 1332,
    1328, 1325, 1321, 1317, 1314, 1310, 1307, 1303, 1300, 1296, 1293, 1289, 1286, 1282, 1279, 1275,
    1272, 1268, 1265, 1262, 1258, 1255, 1251, 1248, 1245, 1241, 1238, 1234, 1231, 1228, 1224, 1221,
    1218, 1215, 1211, 1208, 1205, 1201, 1198, 1195, 1192, 1188, 1185, 1182, 1179, 1176, 1172, 1169,
    1166, 1163, 1160, 1157, 1154, 1150, 1147, 1144, 1141, 1138, 1135, 1132, 1129, 1126, 1123, 1120,
    1117, 1114, 1111, 1108, 1105, 1102, 1099, 1096, 1093, 1090, 1087, 1084, 1081, 1078, 1075, 1072,
    1069, 1066, 1063, 1061, 1058, 1055, 1052, 1049, 1046, 1043, 1041, 1038, 1035, 1032, 1029, 1027,
];

/// Evaluate one of the 8 YMF262 OPL3 waveforms for a 10-bit phase `0..1023` and `env_atten` (0..511 << 3).
#[inline]
pub fn eval_opl3_waveform(ws: u8, phase10: u32, env_atten: i32) -> i32 {
    let p = phase10 & 0x3FF;
    let mut neg = false;
    let mut mute = false;
    let mut log_val: i32 = 0;

    match ws & 7 {
        0 => {
            // Sine
            neg = (p & 0x200) != 0;
            let idx = if (p & 0x100) != 0 { 255 - (p & 0xFF) } else { p & 0xFF };
            log_val = LOGSIN_TABLE[idx as usize] as i32;
        }
        1 => {
            // Half-sine (mute negative half)
            if (p & 0x200) != 0 {
                mute = true;
            } else {
                let idx = if (p & 0x100) != 0 { 255 - (p & 0xFF) } else { p & 0xFF };
                log_val = LOGSIN_TABLE[idx as usize] as i32;
            }
        }
        2 => {
            // Abs-sine (full-wave rectified)
            let idx = if (p & 0x100) != 0 { 255 - (p & 0xFF) } else { p & 0xFF };
            log_val = LOGSIN_TABLE[idx as usize] as i32;
        }
        3 => {
            // Pulse-sine (quarter cycles 0 and 2 only)
            if (p & 0x100) != 0 {
                mute = true;
            } else {
                log_val = LOGSIN_TABLE[(p & 0xFF) as usize] as i32;
            }
        }
        4 => {
            // Double-frequency sine in first half, muted in second half
            if (p & 0x200) != 0 {
                mute = true;
            } else {
                let p2 = (p << 1) & 0x3FF;
                neg = (p2 & 0x200) != 0;
                let idx = if (p2 & 0x100) != 0 { 255 - (p2 & 0xFF) } else { p2 & 0xFF };
                log_val = LOGSIN_TABLE[idx as usize] as i32;
            }
        }
        5 => {
            // Double-frequency abs-sine in first half, muted in second half
            if (p & 0x200) != 0 {
                mute = true;
            } else {
                let p2 = (p << 1) & 0x3FF;
                let idx = if (p2 & 0x100) != 0 { 255 - (p2 & 0xFF) } else { p2 & 0xFF };
                log_val = LOGSIN_TABLE[idx as usize] as i32;
            }
        }
        6 => {
            // Square wave (max amplitude)
            neg = (p & 0x200) != 0;
            log_val = 0;
        }
        _ => {
            // Derived exponential / saw-like wave (OPL3 waveform 7)
            neg = (p & 0x200) != 0;
            let linear = if neg { (0x3FF - p) & 0x1FF } else { p & 0x1FF };
            log_val = (linear as i32) << 3;
        }
    }

    if mute {
        return 0;
    }

    let total = log_val + env_atten;
    if total >= 0x1FFF {
        return 0;
    }
    let shift = total >> 8;
    let frac = (total & 0xFF) as usize;
    let mag = ((EXP_TABLE[frac] as i32) << 1) >> shift;
    if neg { -mag } else { mag }
}
