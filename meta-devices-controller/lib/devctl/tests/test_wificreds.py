import os
import unittest

from devctl.wificreds import parse, render, render_placeholder

OK = {"WIFI_SSID": "n", "WIFI_PSK": "12345678", "WIFI_COUNTRY": "DE"}
TEMPLATE = "@WIFI_SSID@|@WIFI_PSK@|@WIFI_COUNTRY@"
# The template the devctl-network recipe renders.
TEMPLATE_FILE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "..",
                             "recipes-connectivity", "devctl-network", "files", "wpa_supplicant-wlan0.conf.in")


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


def network_block(text):
    """The lines between 'network={' and the closing '}', stripped."""
    lines = [line.strip() for line in text.splitlines()]
    start = lines.index("network={")
    return lines[start + 1:lines.index("}", start)]


class PlaceholderTest(unittest.TestCase):
    """Without credentials the image ships a placeholder network. It must be
    turned off: an enabled network named CHANGE_ME with passphrase CHANGE_ME
    joins any access point set up that way, and root has an empty password
    over SSH until the device is claimed."""

    def setUp(self):
        with open(TEMPLATE_FILE, encoding="utf-8") as fh:
            self.template = fh.read()

    def test_placeholder_network_is_turned_off(self):
        block = network_block(render_placeholder(self.template))
        self.assertIn('ssid="CHANGE_ME"', block)
        self.assertIn('psk="CHANGE_ME"', block)
        self.assertEqual(block.count("disabled=1"), 1)

    def test_placeholder_country_defaults_to_world_and_is_kept(self):
        self.assertIn("country=00", render_placeholder(self.template).splitlines())
        self.assertIn("country=DE", render_placeholder(self.template, "DE").splitlines())

    def test_placeholder_country_is_checked(self):
        with self.assertRaisesRegex(ValueError, "WIFI_COUNTRY"):
            render_placeholder(self.template, "de")

    def test_placeholder_needs_exactly_one_network_block(self):
        for template in ("country=@WIFI_COUNTRY@\n",
                         'network={\n    ssid="@WIFI_SSID@"\n}\nnetwork={\n    psk="@WIFI_PSK@"\n}\n'):
            with self.subTest(template=template):
                with self.assertRaisesRegex(ValueError, "network"):
                    render_placeholder(template)

    def test_real_credentials_render_without_a_disabled_line(self):
        out = render(self.template, OK)
        self.assertEqual(network_block(out), ['ssid="n"', 'psk="12345678"', "key_mgmt=WPA-PSK"])
        self.assertFalse([line for line in out.splitlines() if line.strip().startswith("disabled")])
        self.assertNotIn("CHANGE_ME", out)


if __name__ == "__main__":
    unittest.main()
