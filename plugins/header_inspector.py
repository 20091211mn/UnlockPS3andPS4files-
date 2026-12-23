import os
import struct

PLUGIN_NAME = "PS3/PS4 Binary Header Inspector"
PLUGIN_VERSION = "1.0.0"

MAGIC_MAP = [
    (b"\x7fELF", "ELF Executable", "PS3/PS4"),
    (b"SCE\x00", "PS3 SELF / SPRX Container", "PS3"),
    (b"\x4f\x15\x3d\x1d", "PS4 SELF / SPRX Container", "PS4"),
    (b"\x7fPKG", "PS3 PKG Package", "PS3"),
    (b"\x7fCNT", "PS4 PKG Package", "PS4"),
    (b"PSAR", "PSARC Archive", "PS3/PS4"),
    (b"GNF ", "GNF Texture", "PS4"),
    (b"DDS ", "DDS Texture", "Shared"),
]

ELF_MACHINES = {
    0x14: "PowerPC (32-bit)",
    0x15: "PowerPC64 (PS3 Cell PPU)",
    0x3E: "x86-64 (PS4 AMD Jaguar)",
}

def can_handle(filepath):
    with open(filepath, "rb") as f:
        head = f.read(4)
    if head == b"\x00PSF":
        return False
    return any(head.startswith(m) for m, _, _ in MAGIC_MAP)

def inspect(filepath):
    size = os.path.getsize(filepath)
    with open(filepath, "rb") as f:
        head = f.read(64)

    info = {
        "file": os.path.basename(filepath),
        "size_bytes": size,
        "magic_hex": head[:4].hex().upper(),
    }

    for magic, label, platform in MAGIC_MAP:
        if head.startswith(magic):
            info["format"] = label
            info["platform"] = platform
            break

    if head.startswith(b"\x7fELF") and len(head) >= 20:
        ei_class = head[4]
        ei_data = head[5]
        endian = "<" if ei_data == 1 else ">"
        e_type, e_machine = struct.unpack_from(endian + "HH", head, 16)
        info["bitness"] = "64-bit" if ei_class == 2 else "32-bit"
        info["endianness"] = "Little-Endian" if ei_data == 1 else "Big-Endian"
        info["machine"] = ELF_MACHINES.get(e_machine, f"Unknown (0x{e_machine:02X})")
        info["elf_type"] = e_type
        if ei_data == 2:
            info["porting_note"] = "Big-Endian binary (PS3). Requires architecture rewrite/recompilation for PS4 x86-64."
        else:
            info["porting_note"] = "Little-Endian binary. Already matches PS4 byte order."

    elif head.startswith(b"PSAR") and len(head) >= 16:
        ver_maj, ver_min = struct.unpack_from(">HH", head, 4)
        comp_type = head[8:12].decode("ascii", errors="replace")
        toc_len = struct.unpack_from(">I", head, 12)[0]
        info["psarc_version"] = f"{ver_maj}.{ver_min}"
        info["compression"] = comp_type
        info["toc_length"] = toc_len
        info["porting_note"] = "Archive container detected. Good candidate for asset extraction plugin."

    return info
