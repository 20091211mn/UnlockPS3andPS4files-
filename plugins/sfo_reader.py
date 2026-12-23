import struct

PLUGIN_NAME = "PARAM.SFO Reader (PS3/PS4)"
PLUGIN_VERSION = "1.0.0"

def can_handle(filepath):
    with open(filepath, "rb") as f:
        return f.read(4) == b"\x00PSF"

def inspect(filepath):
    with open(filepath, "rb") as f:
        data = f.read()

    if len(data) < 20 or data[:4] != b"\x00PSF":
        return {"error": "Not a valid PARAM.SFO file"}

    _, version, key_table, data_table, count = struct.unpack_from("<4sIIII", data, 0)
    result = {"_format": "PARAM.SFO", "_count": count}

    for i in range(count):
        off = 20 + i * 16
        key_off, fmt, d_len, _, d_off = struct.unpack_from("<HHIII", data, off)

        k_start = key_table + key_off
        k_end = data.find(b"\x00", k_start)
        key = data[k_start:k_end].decode("utf-8", errors="replace")

        v_start = data_table + d_off
        raw = data[v_start:v_start + d_len]

        if fmt == 0x0404 and d_len == 4:
            val = struct.unpack("<I", raw)[0]
        elif fmt == 0x0204:
            val = raw.split(b"\x00", 1)[0].decode("utf-8", errors="replace")
        else:
            val = raw.hex()

        result[key] = val

    return result
