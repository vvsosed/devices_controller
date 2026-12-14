import unittest

from devctl.wificreds import parse, render

OK = {"WIFI_SSID": "n", "WIFI_PSK": "12345678", "WIFI_COUNTRY": "DE"}
TEMPLATE = "@WIFI_SSID@|@WIFI_PSK@|@WIFI_COUNTRY@"


class ParseTest(unittest.TestCase):
    def test_parse_reads_three_keys_and_ignores_noise(self):
        text = '# c\n\nWIFI_SSID="my net"\nWIFI_PSK=pass=word1\nWIFI_COUNTRY=DE\nOTHER=x\n'
        self.assertEqual(parse(text), {"WIFI_SSID": "my net", "WIFI_PSK": "pass=word1", "WIFI_COUNTRY": "DE"})

    def test_parse_strips_one_pair_of_matching_quotes(self):
        self.assertEqual(parse("WIFI_SSID='a b'\n"), {"WIFI_SSID": "a b"})
        self.assertEqual(parse("WIFI_SSID=\"'x'\"\n"), {"WIFI_SSID": "'x'"})
        self.assertEqual(parse("WIFI_SSID=\"x'\n"), {"WIFI_SSID": "\"x'"})

    def test_parse_handles_windows_line_endings_and_spaces(self):
        text = 'WIFI_SSID = "my net" \r\nWIFI_PSK=  12345678  \r\nWIFI_COUNTRY=DE\r\n'
        self.assertEqual(parse(text), {"WIFI_SSID": "my net", "WIFI_PSK": "12345678", "WIFI_COUNTRY": "DE"})

    def test_parse_ignores_indented_comments_and_lines_without_equals(self):
        self.assertEqual(parse("  # WIFI_SSID=x\njunk\nWIFI_PSK=12345678\n"), {"WIFI_PSK": "12345678"})


class RenderTest(unittest.TestCase):
    def test_render_substitutes_all_fields(self):
        out = render('country=@WIFI_COUNTRY@ ssid="@WIFI_SSID@" psk="@WIFI_PSK@"', OK)
        self.assertEqual(out, 'country=DE ssid="n" psk="12345678"')

    def test_country_defaults_to_world(self):
        self.assertIn("country=00", render("country=@WIFI_COUNTRY@", {"WIFI_SSID": "n", "WIFI_PSK": "12345678"}))

    def test_empty_country_is_world(self):
        self.assertEqual(render("@WIFI_COUNTRY@", {**OK, "WIFI_COUNTRY": ""}), "00")

    def test_rejects_bad_values(self):
        for field, bad in [("WIFI_PSK", "1234567"), ("WIFI_PSK", "x" * 64), ("WIFI_PSK", 'ab"cdefgh'),
                           ("WIFI_SSID", ""), ("WIFI_SSID", 'a"b'), ("WIFI_SSID", "x" * 33),
                           ("WIFI_COUNTRY", "de"), ("WIFI_COUNTRY", "DEU")]:
            with self.subTest(field=field, bad=bad):
                with self.assertRaisesRegex(ValueError, field):
                    render(TEMPLATE, {**OK, field: bad})

    def test_rejects_missing_ssid_and_psk(self):
        for field in ("WIFI_SSID", "WIFI_PSK"):
            creds = {k: v for k, v in OK.items() if k != field}
            with self.subTest(field=field):
                with self.assertRaisesRegex(ValueError, field):
                    render(TEMPLATE, creds)

    def test_rejects_newlines(self):
        for field in ("WIFI_SSID", "WIFI_PSK"):
            for nl in ("\n", "\r"):
                with self.subTest(field=field, nl=repr(nl)):
                    with self.assertRaisesRegex(ValueError, field):
                        render(TEMPLATE, {**OK, field: "abcd" + nl + "efgh"})

    def test_ssid_limit_is_32_bytes_not_characters(self):
        self.assertEqual(render("@WIFI_SSID@", {**OK, "WIFI_SSID": "x" * 32}), "x" * 32)
        wide = "é" * 17  # 17 characters, 34 bytes in UTF-8
        self.assertEqual(len(wide), 17)
        with self.assertRaisesRegex(ValueError, "WIFI_SSID"):
            render("@WIFI_SSID@", {**OK, "WIFI_SSID": wide})
        self.assertEqual(render("@WIFI_SSID@", {**OK, "WIFI_SSID": "é" * 16}), "é" * 16)

    def test_psk_limits_are_8_and_63_characters(self):
        for psk in ("x" * 8, "x" * 63):
            with self.subTest(length=len(psk)):
                self.assertEqual(render("@WIFI_PSK@", {**OK, "WIFI_PSK": psk}), psk)

    def test_psk_limit_is_bytes_not_characters(self):
        two_byte = "\u00e9"
        for count, accepted in ((4, True), (21, True), (32, False)):
            with self.subTest(chars=count):
                psk = two_byte * count
                if accepted:
                    self.assertEqual(render("@WIFI_PSK@", {**OK, "WIFI_PSK": psk}), psk)
                else:
                    with self.assertRaisesRegex(ValueError, "WIFI_PSK"):
                        render("@WIFI_PSK@", {**OK, "WIFI_PSK": psk})

    def test_rejects_control_characters(self):
        for field in ("WIFI_SSID", "WIFI_PSK"):
            for ch in ("\x00", "\t", "\x1f", "\x7f"):
                with self.subTest(field=field, ch=repr(ch)):
                    value = "abcd" + ch + "efgh"
                    with self.assertRaisesRegex(ValueError, field) as ctx:
                        render(TEMPLATE, {**OK, field: value})
                    self.assertNotIn("abcd", str(ctx.exception))

    def test_64_hex_digits_psk_is_rejected(self):
        with self.assertRaisesRegex(ValueError, "WIFI_PSK"):
            render("@WIFI_PSK@", {**OK, "WIFI_PSK": "0123456789abcdef" * 4})

    def test_backslash_is_passed_through_unchanged(self):
        out = render('ssid="@WIFI_SSID@" psk="@WIFI_PSK@"', {**OK, "WIFI_SSID": "a\\b", "WIFI_PSK": "pass\\word1"})
        self.assertEqual(out, 'ssid="a\\b" psk="pass\\word1"')

    def test_error_messages_do_not_echo_the_password(self):
        secret = "sh0rt!"
        with self.assertRaises(ValueError) as ctx:
            render(TEMPLATE, {**OK, "WIFI_PSK": secret})
        self.assertNotIn(secret, str(ctx.exception))
        secret = 'bad"quote-pass'
        with self.assertRaises(ValueError) as ctx:
            render(TEMPLATE, {**OK, "WIFI_PSK": secret})
        self.assertNotIn(secret, str(ctx.exception))

    def test_substituted_value_is_not_substituted_again(self):
        out = render("@WIFI_SSID@ @WIFI_PSK@", {**OK, "WIFI_SSID": "@WIFI_PSK@"})
        self.assertEqual(out, "@WIFI_PSK@ 12345678")


if __name__ == "__main__":
    unittest.main()
