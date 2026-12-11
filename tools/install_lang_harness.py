import pathlib

ROOT = pathlib.Path(__file__).resolve().parents[1]
INSTALL = ROOT / "package/install.sh"
LANG_DIR = ROOT / "package/lang"


def shell_function(source, name):
    start = source.index(name + "() {")
    first_line = source[start:source.index("\n", start)]
    if first_line.count("{") == first_line.count("}"):
        return first_line + "\n"
    return source[start:source.index("\n}\n", start) + 3]


def prelude(language="en"):
    source = INSTALL.read_text()
    loaded = "".join(f'. "{LANG_DIR / (code + ".sh")}"\n' for code in dict.fromkeys(("en", language)))
    return loaded + shell_function(source, "msg") + shell_function(source, "say")


def english_messages():
    messages = {}
    for line in (LANG_DIR / "en.sh").read_text().splitlines():
        key, _, value = line.partition("=")
        messages[key[len("MSG_"):]] = value[1:-1].replace("'\\''", "'")
    return messages
