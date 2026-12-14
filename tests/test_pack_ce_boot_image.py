import struct
import unittest

from tools.pack_ce_boot_image import (
    IMAGE_LBA,
    MANIFEST_MAGIC,
    MANIFEST_VERSION,
    SECTOR_SIZE,
    build_boot_image,
)


def make_msbin():
    data = b"CE SH3 TEST IMAGE"
    checksum = sum(data) & 0xFFFFFFFF
    base = 0xAC000000
    header = b"B000FF\n" + struct.pack("<II", base, len(data))
    record = struct.pack("<III", base, len(data), checksum) + data
    end = struct.pack("<III", 0, base, 0)
    return header + record + end


class CEBOOTImageTests(unittest.TestCase):
    def test_manifest_and_sector_layout(self):
        msbin = make_msbin()
        packed = build_boot_image(msbin, 0xAC000000, 0x800000)
        self.assertEqual(len(packed) % SECTOR_SIZE, 0)
        self.assertEqual(packed[:8], MANIFEST_MAGIC)
        version, image_lba, file_size, ram_start, ram_size, checksum = (
            struct.unpack_from("<IIIIII", packed, 8)
        )
        self.assertEqual(version, MANIFEST_VERSION)
        self.assertEqual(image_lba, IMAGE_LBA)
        self.assertEqual(file_size, len(msbin))
        self.assertEqual(ram_start, 0xAC000000)
        self.assertEqual(ram_size, 0x800000)
        self.assertEqual(checksum, sum(packed[:28]) & 0xFFFFFFFF)
        self.assertEqual(packed[SECTOR_SIZE:SECTOR_SIZE + len(msbin)], msbin)
        self.assertEqual(
            packed[SECTOR_SIZE + len(msbin):],
            b"\x00" * (len(packed) - SECTOR_SIZE - len(msbin)),
        )

    def test_rejects_image_outside_selected_ram(self):
        with self.assertRaises(ValueError):
            build_boot_image(make_msbin(), 0xAC000000, 0x1000)


if __name__ == "__main__":
    unittest.main()
