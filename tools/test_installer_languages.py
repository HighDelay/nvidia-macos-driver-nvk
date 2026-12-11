#!/usr/bin/env python3
import re
import subprocess
import tempfile
import unittest
from pathlib import Path

from install_lang_harness import INSTALL, LANG_DIR, english_messages, prelude

CODES = ("en", "zh", "vi")
LINE = re.compile(r"MSG_([A-Z][A-Z0-9_]*)='((?:[^']|'\\'')*)'")
PLACEHOLDER = re.compile(r"%[^%\s'\"]?")


def parse(code):
    messages = {}
    for number, line in enumerate((LANG_DIR / (code + ".sh")).read_text(encoding="utf-8").splitlines(), 1):
        match = LINE.fullmatch(line)
        if match is None:
            raise AssertionError(f"{code}.sh line {number} is not a single MSG_KEY='value' assignment")
        if match[1] in messages:
            raise AssertionError(f"{code}.sh defines {match[1]} twice")
        messages[match[1]] = match[2].replace("'\\''", "'")
    return messages


def placeholders(template):
    return PLACEHOLDER.findall(template)


def argument_tokens(text):
    tokens, current, depth, quoted, i = [], "", 0, False, 0
    while i < len(text):
        c = text[i]
        if quoted:
            if c == "\\":
                current += text[i:i + 2]; i += 2; continue
            if text.startswith("$(", i):
                depth += 1; current += "$("; i += 2; continue
            if c == ")" and depth:
                depth -= 1
            elif c == '"' and not depth:
                quoted = False
            current += c; i += 1; continue
        if depth:
            if text.startswith("$(", i):
                depth += 1; current += "$("; i += 2; continue
            if c == ")":
                depth -= 1
            current += c; i += 1; continue
        if c == '"':
            quoted = True; current += c
        elif c in " \t":
            if current:
                tokens.append(current); current = ""
        elif c in ";)&|\n>":
            break
        else:
            current += c
        i += 1
    if current:
        tokens.append(current)
    return tokens


class InstallerLanguageFiles(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.messages = {code: parse(code) for code in CODES}
        cls.source = INSTALL.read_text(encoding="utf-8")

    def test_every_key_exists_in_every_language(self):
        english = set(self.messages["en"])
        for code in CODES[1:]:
            with self.subTest(language=code):
                self.assertEqual(sorted(english - set(self.messages[code])), [])
                self.assertEqual(sorted(set(self.messages[code]) - english), [])

    def test_printf_placeholders_match_in_count_and_order(self):
        for key, template in self.messages["en"].items():
            for code in CODES[1:]:
                with self.subTest(key=key, language=code):
                    self.assertEqual(placeholders(self.messages[code][key]), placeholders(template))
        allowed = {"%s", "%d", "%%"}
        for code in CODES:
            for key, template in self.messages[code].items():
                with self.subTest(key=key, language=code, check="only %s %d %%"):
                    self.assertLessEqual(set(placeholders(template)), allowed)

    def test_translations_are_present_and_not_copies_of_english(self):
        identical_by_design = {"STEP_BOOT_ARGS", "WEBKIT_KEXT"}
        for code in CODES[1:]:
            for key, template in self.messages[code].items():
                with self.subTest(key=key, language=code):
                    self.assertTrue(template.strip())
                    if template == self.messages["en"][key]:
                        self.assertIn(key, identical_by_design)
        for key, template in self.messages["zh"].items():
            with self.subTest(key=key, language="zh"):
                if key != "WEBKIT_KEXT":
                    self.assertTrue(re.search(r"[\u4e00-\u9fff]", template))
        for key, template in self.messages["vi"].items():
            with self.subTest(key=key, language="vi"):
                if key not in {"STEP_BOOT_ARGS", "WEBKIT_KEXT"}:
                    self.assertTrue(re.search(r"[\u00c0-\u1ef9]", template))

    def test_each_file_passes_bash_n(self):
        for code in CODES:
            with self.subTest(language=code):
                result = subprocess.run(["/bin/bash", "-n", str(LANG_DIR / (code + ".sh"))], capture_output=True, text=True)
                self.assertEqual(result.returncode, 0, result.stderr)

    def test_each_file_defines_nothing_but_message_variables(self):
        script = ('before=$(compgen -v | sort); . "$1"; after=$(compgen -v | sort)\n'
                  'comm -13 <(printf "%s\\n" "$before") <(printf "%s\\n" "$after") | grep -v "^MSG_[A-Z0-9_]*$" | grep -vxE "PIPESTATUS|before|after"\n'
                  'declare -F\n')
        for code in CODES:
            with self.subTest(language=code):
                result = subprocess.run(["/bin/bash", "-c", script, "x", str(LANG_DIR / (code + ".sh"))],
                                        capture_output=True, text=True)
                self.assertEqual(result.stdout.strip(), "", result.stdout)
                self.assertEqual(result.stderr.strip(), "", result.stderr)

    def test_files_carry_no_comments_and_no_command_substitution(self):
        for code in CODES:
            text = (LANG_DIR / (code + ".sh")).read_text(encoding="utf-8")
            self.assertNotIn("$(", text)
            self.assertNotIn("`", text)
            self.assertFalse(any(line.lstrip().startswith("#") for line in text.splitlines()))

    def test_install_sh_references_only_defined_keys_and_leaves_none_unused(self):
        used = set(re.findall(r"\b(?:msg|say) ([A-Z][A-Z0-9_]*)", self.source))
        defined = set(self.messages["en"])
        self.assertEqual(sorted(used - defined), [], "install.sh uses an undefined key")
        self.assertEqual(sorted(defined - used), [], "a key is defined but never used")

    def test_call_sites_pass_as_many_arguments_as_the_template_has_placeholders(self):
        for match in re.finditer(r"\b(?:msg|say) ([A-Z][A-Z0-9_]*)([^\n]*)", self.source):
            key, rest = match[1], match[2]
            wanted = len(placeholders(self.messages["en"][key]))
            with self.subTest(key=key):
                self.assertEqual(len(argument_tokens(rest.lstrip())), wanted, match[0])

    def test_install_sh_keeps_no_english_prose_outside_the_message_files(self):
        prose = re.compile(r'(?:echo|printf|die|ok|step) (?:-\w+ )?[\'"][^\'"$]*[A-Za-z]{4,} [a-z]{3,}')
        allowed = ("STOP: expected --payload", "STOP: --payload requires", "STOP: --efi-target requires", "STOP: NULLMOTH_AI must be",
                   "STOP: the language files in", "CHECK PASS", "ExecutablePath=", "ioreg ", "Arch=x86_64")
        offenders = []
        for number, line in enumerate(self.source.splitlines(), 1):
            if "msg " in line or "say " in line:
                continue
            if prose.search(line) and not any(token in line for token in allowed):
                offenders.append(f"{number}: {line.strip()[:120]}")
        stripped = [line for line in offenders if not re.search(r"cat > |BACKUP-DIAGNOSTIC|<<", line)]
        self.assertEqual(stripped, [])

    def test_harness_renders_the_english_text_the_old_installer_printed(self):
        english = english_messages()
        self.assertEqual(english["UNDO"], "Undo: sudo ./uninstall.sh %s")
        script = prelude() + 'msg UNDO /Library/NullMoth/backup-1; echo\nmsg NO_SUCH_KEY; echo\n'
        result = subprocess.run(["/bin/bash", "-c", script], capture_output=True, text=True)
        self.assertEqual(result.stdout.splitlines(), ["Undo: sudo ./uninstall.sh /Library/NullMoth/backup-1", "NO_SUCH_KEY"])

    def test_a_missing_key_falls_back_to_english(self):
        with tempfile.TemporaryDirectory() as folder:
            trimmed = Path(folder) / "zh.sh"
            trimmed.write_text("".join(line + "\n" for line in (LANG_DIR / "zh.sh").read_text(encoding="utf-8").splitlines()
                                       if not line.startswith("MSG_UNDO=")), encoding="utf-8")
            script = (prelude() + f'. "{trimmed}"\n' + 'msg UNDO x; echo\nmsg OK_BACKUP; echo\n')
            result = subprocess.run(["/bin/bash", "-c", script], capture_output=True, text=True)
        self.assertEqual(result.stdout.splitlines(), ["Undo: sudo ./uninstall.sh x", self.messages["zh"]["OK_BACKUP"]])


if __name__ == "__main__":
    unittest.main()
