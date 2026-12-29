import os
import unittest

from devctl.wificreds import given, parse, render, render_placeholder

OK = {"WIFI_SSID": "n", "WIFI_PSK": "12345678", "WIFI_COUNTRY": "DE"}
AP = {"AP_SSID": "a", "AP_PSK": "abcdefgh", "WIFI_COUNTRY": "DE"}
TEMPLATE = "@WIFI_SSID@|@WIFI_PSK@|@WIFI_COUNTRY@"
# The files of the devctl-network recipe: the two templates it renders, and
# the example of the credentials file.
FILES = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "..",
                     "recipes-connectivity", "devctl-network", "files")
TEMPLATE_FILE = os.path.join(FILES, "wpa_supplicant-home0.conf.in")
AP_TEMPLATE_FILE = os.path.join(FILES, "wpa_supplicant-ap0.conf.in")
EXAMPLE_FILE = os.path.join(FILES, "wifi-credentials.env.example")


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


class AccessPointTest(unittest.TestCase):
    """The board's own network. Its name and password come from the same file;
    an open access point, or one whose password is public (the example's, the
    placeholder's), must never come out of a build."""

    def setUp(self):
        with open(AP_TEMPLATE_FILE, encoding="utf-8") as fh:
            self.template = fh.read()
        with open(EXAMPLE_FILE, encoding="utf-8") as fh:
            self.example = fh.read()

    def test_parse_reads_the_access_point_keys(self):
        self.assertEqual(parse("AP_SSID=a\nAP_PSK=abcdefgh\n"), {"AP_SSID": "a", "AP_PSK": "abcdefgh"})

    def test_given(self):
        for creds, network, expected in (({}, "AP", False), (OK, "AP", False), (OK, "WIFI", True),
                                         (AP, "WIFI", False),
                                         ({"AP_PSK": "x"}, "AP", True), ({"AP_SSID": ""}, "AP", True)):
            with self.subTest(creds=creds, network=network):
                self.assertIs(given(creds, network), expected)

    def test_template(self):
        out = render(self.template, {**OK, **AP}, "AP")
        self.assertEqual(network_block(out), ["mode=2", 'ssid="a"', 'psk="abcdefgh"', "frequency=2412",
                                              "key_mgmt=WPA-PSK", "proto=RSN", "pairwise=CCMP", "group=CCMP",
                                              "wps_disabled=1"])
        self.assertIn("country=DE", out.splitlines())
        self.assertNotIn("@", "".join(line for line in out.splitlines() if not line.startswith("#")))

    def test_bad_values_are_refused_by_name(self):
        for field, bad in (("AP_SSID", ""), ("AP_SSID", "x" * 33), ("AP_SSID", 'a"b'),
                           ("AP_PSK", ""), ("AP_PSK", "1234567"), ("AP_PSK", "x" * 64), ("AP_PSK", 'ab"cdefgh')):
            with self.subTest(field=field, bad=bad):
                with self.assertRaisesRegex(ValueError, field) as ctx:
                    render(self.template, {**AP, field: bad}, "AP")
                if bad:
                    self.assertNotIn(bad, str(ctx.exception))

    def test_one_missing_value_is_refused(self):
        for field in ("AP_SSID", "AP_PSK"):
            with self.subTest(field=field), self.assertRaisesRegex(ValueError, field):
                render(self.template, {k: v for k, v in AP.items() if k != field}, "AP")

    def test_same_name_as_the_home_network_is_refused(self):
        """home0 would find the board's own access point and could join it."""
        with self.assertRaisesRegex(ValueError, "AP_SSID.*WIFI_SSID"):
            render(self.template, {**OK, **AP, "AP_SSID": OK["WIFI_SSID"]}, "AP")

    def test_placeholder_is_turned_off(self):
        block = network_block(render_placeholder(self.template, "", "AP"))
        self.assertEqual(block[0], "disabled=1")
        self.assertIn('ssid="CHANGE_ME"', block)

    def test_the_example_file_sets_no_access_point(self):
        self.assertFalse(given(parse(self.example), "AP"))
        for key in ("AP_SSID", "AP_PSK"):
            self.assertIn("#%s=" % key, self.example.splitlines())


if __name__ == "__main__":
    unittest.main()
