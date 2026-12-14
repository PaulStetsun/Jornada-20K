import struct
import unittest

from tools.check_ce_image import ImageFormatError, parse_msbin, validate_ram_window

MAGIC = b"B000FF\n"


def make_msbin(records, *, entry, header=True):
    payload = bytearray()
    all_records = list(records)
    if header:
        if all_records:
            lo = min(address for address, data in all_records)
            hi = max(address + len(data) for address, data in all_records)
        else:
            lo, hi = 0, 1
        payload += MAGIC
        payload += struct.pack("<II", lo, hi - lo)
    for address, data in all_records:
        checksum = sum(data) & 0xFFFFFFFF
        payload += struct.pack("<III", address, len(data), checksum)
        payload += data
    payload += struct.pack("<III", 0, entry, 0)
    return bytes(payload)


class MsBinParserTests(unittest.TestCase):
    def test_valid_b000ff_image(self):
        image = make_msbin(
            [(0xAC000000, b"\x01\x02\x03\x04"), (0xAC000100, b"ABC")],
            entry=0xAC000000,
        )
        info = parse_msbin(image)
        self.assertTrue(info.has_header)
        self.assertEqual(info.image_start, 0xAC000000)
        self.assertEqual(info.image_span, 0x103)
        self.assertEqual(info.segment_count, 2)
        self.assertEqual(info.total_data_bytes, 7)
        self.assertEqual(info.entry_point, 0xAC000000)
        self.assertTrue(info.entry_point_is_in_data)

    def test_valid_headerless_stream_when_explicitly_allowed(self):
        image = make_msbin([(0x1000, b"abc")], entry=0x1000, header=False)
        with self.assertRaises(ImageFormatError):
            parse_msbin(image)
        self.assertFalse(parse_msbin(image, require_header=False).has_header)

    def test_checksum_mismatch_rejected(self):
        image = bytearray(make_msbin([(0x1000, b"abc")], entry=0x1000))
        # First record checksum is 8 bytes after its 12-byte file header.
        image[len(MAGIC) + 8 + 8] ^= 1
        with self.assertRaisesRegex(ImageFormatError, "checksum mismatch"):
            parse_msbin(bytes(image))

    def test_truncated_record_rejected(self):
        image = make_msbin([(0x1000, b"abcdef")], entry=0x1000)
        with self.assertRaisesRegex(ImageFormatError, "only"):
            parse_msbin(image[:-15])

    def test_missing_execution_record_rejected(self):
        image = bytearray(make_msbin([(0x1000, b"abc")], entry=0x1000))
        del image[-12:]
        with self.assertRaisesRegex(ImageFormatError, "missing final"):
            parse_msbin(bytes(image))

    def test_header_span_must_match_records(self):
        image = bytearray(make_msbin([(0x1000, b"abc")], entry=0x1000))
        # Corrupt declared span from 3 bytes to 4 bytes.
        struct.pack_into("<I", image, len(MAGIC) + 4, 4)
        with self.assertRaisesRegex(ImageFormatError, "header image span"):
            parse_msbin(bytes(image))

    def test_ram_window_accepts_fitting_image(self):
        info = parse_msbin(
            make_msbin([(0xAC000000, b"boot"), (0xAC000100, b"kernel")],
                       entry=0xAC000000)
        )
        validate_ram_window(info, 0xAC000000, 0x800000)

    def test_ram_window_rejects_out_of_range_record(self):
        info = parse_msbin(
            make_msbin([(0xAC7FFFFE, b"1234")], entry=0xAC7FFFFE)
        )
        with self.assertRaisesRegex(ImageFormatError, "does not fit RAM"):
            validate_ram_window(info, 0xAC000000, 0x800000)

    def test_ram_window_rejects_out_of_range_entry(self):
        info = parse_msbin(
            make_msbin([(0xAC000000, b"boot")], entry=0xAD000000)
        )
        with self.assertRaisesRegex(ImageFormatError, "entry point"):
            validate_ram_window(info, 0xAC000000, 0x800000)


if __name__ == "__main__":
    unittest.main()
