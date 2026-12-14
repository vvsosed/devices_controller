"""Parse and validate the owner's Wi-Fi credentials at build time.

Used by the devctl-network recipe (through BBIMPORTS) and by the host tests.
Error messages name the field and the problem but never echo a value.
"""
import re

KEYS = ("WIFI_SSID", "WIFI_PSK", "WIFI_COUNTRY")

_TOKEN = re.compile(r"@(WIFI_SSID|WIFI_PSK|WIFI_COUNTRY)@")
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


def render(template, creds):
    """Substitute @WIFI_SSID@, @WIFI_PSK@ and @WIFI_COUNTRY@ in template.

    Raises ValueError, naming the field, when a value would produce a
    wpa_supplicant configuration that never associates. Backslashes are passed
    through unchanged: inside a quoted wpa_supplicant string they are literal.
    """
    ssid = creds.get("WIFI_SSID", "")
    psk = creds.get("WIFI_PSK", "")
    country = creds.get("WIFI_COUNTRY", "") or "00"

    if not ssid:
        raise ValueError("WIFI_SSID is empty or missing")
    _check_quotable("WIFI_SSID", ssid)
    if len(ssid.encode("utf-8")) > 32:
        raise ValueError("WIFI_SSID is longer than 32 bytes in UTF-8")

    _check_quotable("WIFI_PSK", psk)
    size = len(psk.encode("utf-8"))
    if not 8 <= size <= 63:
        raise ValueError("WIFI_PSK must be 8 to 63 bytes in UTF-8 (%d given)" % size)

    if country != "00" and not _COUNTRY.fullmatch(country):
        raise ValueError("WIFI_COUNTRY must be 00 or two upper-case letters")

    values = {"WIFI_SSID": ssid, "WIFI_PSK": psk, "WIFI_COUNTRY": country}
    return _TOKEN.sub(lambda m: values[m.group(1)], template)


PLACEHOLDER = "CHANGE_ME"
_NETWORK = re.compile(r"^network=\{\n", re.MULTILINE)


def render_placeholder(template, country=""):
    """The configuration shipped when no credentials were given.

    The network block gets the name and passphrase CHANGE_ME and the line
    disabled=1 right after "network={": wpa_supplicant then joins nothing
    (the block can still be filled in and enabled at runtime with wpa_cli).
    Without that line wlan0 would join any access point named CHANGE_ME with
    that passphrase. Raises ValueError for a bad country, or when the template
    does not have exactly one "network={" line.
    """
    text = render(template, {"WIFI_SSID": PLACEHOLDER, "WIFI_PSK": PLACEHOLDER, "WIFI_COUNTRY": country})
    text, count = _NETWORK.subn("network={\n    disabled=1\n", text)
    if count != 1:
        raise ValueError("the template must have exactly one 'network={' line (%d found)" % count)
    return text
