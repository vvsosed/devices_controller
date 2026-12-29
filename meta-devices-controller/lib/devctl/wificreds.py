"""Parse and validate the owner's Wi-Fi credentials at build time.

Two networks: "WIFI", the home network the board joins, and "AP", the access
point it offers. Each has a name and a password (<network>_SSID and
<network>_PSK); the country, WIFI_COUNTRY, is that of both.

Used by the devctl-network recipe (through BBIMPORTS) and by the host tests.
Error messages name the field and the problem but never echo a value.
"""
import re

KEYS = ("WIFI_SSID", "WIFI_PSK", "WIFI_COUNTRY", "AP_SSID", "AP_PSK")

_TOKEN = re.compile("@(%s)@" % "|".join(KEYS))
_COUNTRY = re.compile(r"[A-Z]{2}")


def parse(text):
    """Read KEY=value lines; keep only the known keys.

    Blank lines, '#' comment lines, lines without '=' and unknown keys are
    ignored. A line is split on its first '='; whitespace around key and value
    is dropped, then one pair of matching quotes around the value is removed.
    """
    creds = {}
    for line in text.splitlines():
        line = line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, _, value = line.partition("=")
        key = key.strip()
        if key not in KEYS:
            continue
        value = value.strip()
        if len(value) >= 2 and value[0] == value[-1] and value[0] in "\"'":
            value = value[1:-1]
        creds[key] = value
    return creds


def _check_quotable(field, value):
    if '"' in value:
        raise ValueError("%s must not contain a double quote" % field)
    if any(ord(c) < 0x20 or ord(c) == 0x7F for c in value):
        raise ValueError("%s must not contain a control character (line break, tab, NUL, DEL, ...)" % field)


def given(creds, network="WIFI"):
    """True when the file sets the network's name or its password, even to
    nothing: a half-filled network is an error (render), not a missing one."""
    return "%s_SSID" % network in creds or "%s_PSK" % network in creds


def render(template, creds, network="WIFI"):
    """Substitute @<network>_SSID@, @<network>_PSK@ and @WIFI_COUNTRY@.

    Raises ValueError, naming the field, when a value would produce a
    wpa_supplicant configuration that does not work. Backslashes are passed
    through unchanged: inside a quoted wpa_supplicant string they are literal.
    """
    ssid_key = "%s_SSID" % network
    psk_key = "%s_PSK" % network
    ssid = creds.get(ssid_key, "")
    psk = creds.get(psk_key, "")
    country = creds.get("WIFI_COUNTRY", "") or "00"

    if not ssid:
        raise ValueError("%s is empty or missing" % ssid_key)
    _check_quotable(ssid_key, ssid)
    if len(ssid.encode("utf-8")) > 32:
        raise ValueError("%s is longer than 32 bytes in UTF-8" % ssid_key)
    if network == "AP" and ssid == creds.get("WIFI_SSID"):
        raise ValueError("AP_SSID must not be the same as WIFI_SSID: the board would find "
                         "its own access point and could join it instead of the home network")

    _check_quotable(psk_key, psk)
    size = len(psk.encode("utf-8"))
    if not 8 <= size <= 63:
        raise ValueError("%s must be 8 to 63 bytes in UTF-8 (%d given)" % (psk_key, size))

    if country != "00" and not _COUNTRY.fullmatch(country):
        raise ValueError("WIFI_COUNTRY must be 00 or two upper-case letters")

    values = {ssid_key: ssid, psk_key: psk, "WIFI_COUNTRY": country}
    return _TOKEN.sub(lambda m: values[m.group(1)], template)


PLACEHOLDER = "CHANGE_ME"
_NETWORK = re.compile(r"^network=\{\n", re.MULTILINE)


def render_placeholder(template, country="", network="WIFI"):
    """The configuration shipped when the network was not given.

    The network block gets the name and passphrase CHANGE_ME and the line
    disabled=1 right after "network={": wpa_supplicant then neither joins nor
    offers a network (the block can still be filled in and enabled at runtime
    with wpa_cli). Without that line the board would join any access point
    named CHANGE_ME with that passphrase, or be one. Raises ValueError for a bad country, or when the template
    does not have exactly one "network={" line.
    """
    text = render(template, {"%s_SSID" % network: PLACEHOLDER, "%s_PSK" % network: PLACEHOLDER,
                             "WIFI_COUNTRY": country}, network)
    text, count = _NETWORK.subn("network={\n    disabled=1\n", text)
    if count != 1:
        raise ValueError("the template must have exactly one 'network={' line (%d found)" % count)
    return text
