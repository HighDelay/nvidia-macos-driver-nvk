#!/usr/bin/env python3
import hashlib
import os
import pty
import re
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

from install_lang_harness import INSTALL, LANG_DIR

SOURCE = INSTALL.read_text(encoding="utf-8")
OPTIONS = SOURCE[SOURCE.index("INTEL_PANEL_CHOICE=ask"):SOURCE.index("\nvalid_lang() {")]
SELECTION = SOURCE[SOURCE.index("valid_lang() {"):SOURCE.index("load_language_file() {")]
LOADING = SOURCE[SOURCE.index("load_language_file() {"):SOURCE.index("\nKEXTS=")]
INTEGRITY_LOOP = SOURCE[SOURCE.index("for code in en zh vi; do"):SOURCE.index('ok "$(msg OK_INTEGRITY)"')]
PROMPT_LINE = "1) English [default]  2) 中文  3) Tiếng Việt"
CLEAN_ENV = {"PATH": "/usr/bin:/bin:/usr/sbin:/sbin"}


def selection_script():
    return 'set -u\nHERE=/nonexistent\n' + OPTIONS + "\n" + SELECTION + '\nchoose_language\nprintf "\\nCHOSEN=%s\\n" "$LANG_CHOICE"\n'


def run_selection(arguments=(), env=None, answer=None):
    script = selection_script()
    environment = dict(CLEAN_ENV, **(env or {}))
    if answer is None:
        return subprocess.run(["/bin/bash", "-c", script, "install.sh", *arguments], env=environment,
                              stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=10)
    master, slave = pty.openpty()
    try:
        os.write(master, (answer + "\n").encode())
        return subprocess.run(["/bin/bash", "-c", script, "install.sh", *arguments], env=environment,
                              stdin=slave, capture_output=True, text=True, timeout=10)
    finally:
        os.close(master)
        os.close(slave)


def chosen(result):
    match = re.search(r"^CHOSEN=(.*)$", result.stdout, re.M)
    return match[1] if match else None


class Selection(unittest.TestCase):
    def test_flag_selects_each_language_without_prompting(self):
        for code in ("en", "zh", "vi"):
            with self.subTest(language=code):
                result = run_selection([f"--lang={code}"], answer="3")
                self.assertEqual(chosen(result), code)
                self.assertNotIn(PROMPT_LINE, result.stdout)

    def test_flag_wins_over_the_environment(self):
        self.assertEqual(chosen(run_selection(["--lang=vi"], {"NULLMOTH_LANG": "zh"})), "vi")

    def test_environment_is_used_when_there_is_no_flag(self):
        for code in ("en", "zh", "vi"):
            with self.subTest(language=code):
                result = run_selection([], {"NULLMOTH_LANG": code}, answer="2" if code != "zh" else "3")
                self.assertEqual(chosen(result), code)
                self.assertNotIn(PROMPT_LINE, result.stdout)

    def test_an_unknown_flag_value_is_refused(self):
        result = run_selection(["--lang=fr"])
        self.assertEqual(result.returncode, 2)
        self.assertIn("STOP: expected", result.stderr)
        self.assertIn("--lang=en|zh|vi", result.stderr)

    def test_other_options_still_parse_beside_the_language_flag(self):
        script = selection_script() + 'printf "AUDIO=%s DLSS=%s\\n" "$AUDIO_CHOICE" "$DLSS_CHOICE"\n'
        result = subprocess.run(["/bin/bash", "-c", script, "install.sh", "--audio=yes", "--lang=zh", "--dlss=no"],
                                env=CLEAN_ENV, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=10)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("AUDIO=yes DLSS=no", result.stdout)
        self.assertEqual(chosen(result), "zh")

    def test_without_a_terminal_english_is_chosen_silently(self):
        result = run_selection()
        self.assertEqual(chosen(result), "en")
        self.assertEqual(result.stdout.strip(), "CHOSEN=en")
        self.assertEqual(result.stderr, "")

    def test_an_unknown_environment_value_without_a_terminal_means_english(self):
        self.assertEqual(chosen(run_selection([], {"NULLMOTH_LANG": "fr"})), "en")

    def test_terminal_prompt_asks_once_and_maps_the_answers(self):
        cases = {"": "en", "1": "en", "2": "zh", "3": "vi", "4": "en", "x": "en", "zh": "zh", "vi": "vi",
                 " 2 ": "zh", "中文": "zh", "Tiếng Việt": "vi", "22": "en", "0": "en"}
        for answer, code in cases.items():
            with self.subTest(answer=answer):
                result = run_selection(answer=answer)
                self.assertEqual(chosen(result), code)
                self.assertEqual(result.stdout.count(PROMPT_LINE), 1)

    def test_terminal_prompt_with_no_input_means_english(self):
        master, slave = pty.openpty()
        os.close(master)
        try:
            result = subprocess.run(["/bin/bash", "-c", selection_script(), "install.sh"], env=CLEAN_ENV, stdin=slave,
                                    capture_output=True, text=True, timeout=10)
        finally:
            os.close(slave)
        self.assertEqual(chosen(result), "en")

    def test_an_unknown_environment_value_on_a_terminal_still_asks(self):
        result = run_selection([], {"NULLMOTH_LANG": "fr"}, answer="3")
        self.assertEqual(chosen(result), "vi")
        self.assertEqual(result.stdout.count(PROMPT_LINE), 1)


class Loading(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.package = Path(self.temp.name) / "pkgroot"
        shutil.copytree(LANG_DIR, self.package / "lang")
        (self.package / "other").write_text("payload")
        self.write_sums()

    def write_sums(self, skip=()):
        rows = [f"{hashlib.sha256(p.read_bytes()).hexdigest()}  ./{p.relative_to(self.package).as_posix()}\n"
                for p in sorted(self.package.rglob("*")) if p.is_file() and p.name != "SHA256SUMS"
                and p.relative_to(self.package).as_posix() not in skip]
        (self.package / "SHA256SUMS").write_text("".join(rows))

    def load(self, language, tail='msg OK_BACKUP; echo\n'):
        script = ('set -u\nHERE="$1"\nLANG_CHOICE="$2"\n' + SELECTION + LOADING.replace("/var/tmp/", "$TMPDIR/") + "\n" + tail)
        scratch = Path(self.temp.name) / "scratch"
        scratch.mkdir(exist_ok=True)
        return subprocess.run(["/bin/bash", "-c", script, "install.sh", str(self.package), language],
                              env=dict(CLEAN_ENV, TMPDIR=str(scratch)), capture_output=True, text=True, timeout=10), scratch

    def test_verified_files_load_and_render_in_the_chosen_language(self):
        for code, word in (("en", "backup written"), ("zh", "备份已完成"), ("vi", "đã ghi xong bản sao lưu")):
            with self.subTest(language=code):
                result, scratch = self.load(code)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(result.stdout.strip(), word)
                self.assertEqual(list(scratch.iterdir()), [])

    def test_a_tampered_language_file_is_refused_even_when_another_language_is_chosen(self):
        (self.package / "lang/en.sh").write_text("MSG_OK_BACKUP='tampered'\n")
        for code in ("en", "zh"):
            with self.subTest(language=code):
                result, scratch = self.load(code)
                self.assertEqual(result.returncode, 1)
                self.assertIn("STOP:", result.stderr)
                self.assertNotIn("tampered", result.stdout)
                self.assertEqual(list(scratch.iterdir()), [])

    def test_a_tampered_chosen_language_file_is_refused(self):
        (self.package / "lang/vi.sh").write_text("MSG_OK_BACKUP='tampered'\n")
        result, _ = self.load("vi")
        self.assertEqual(result.returncode, 1)
        self.assertNotIn("tampered", result.stdout)

    def test_tampering_with_an_unchosen_language_does_not_stop_the_chosen_one_here(self):
        (self.package / "lang/vi.sh").write_text("MSG_OK_BACKUP='tampered'\n")
        result, _ = self.load("zh")
        self.assertEqual(result.returncode, 0)

    def test_a_missing_language_file_is_refused(self):
        (self.package / "lang/zh.sh").unlink()
        result, _ = self.load("zh")
        self.assertEqual(result.returncode, 1)
        self.assertIn("STOP:", result.stderr)

    def test_a_language_file_without_a_checksum_line_is_refused(self):
        self.write_sums(skip=("lang/zh.sh",))
        result, _ = self.load("zh")
        self.assertEqual(result.returncode, 1)

    def test_a_duplicate_checksum_line_is_refused(self):
        with (self.package / "SHA256SUMS").open("a") as manifest:
            manifest.write(f"{hashlib.sha256((self.package / 'lang/zh.sh').read_bytes()).hexdigest()}  ./lang/zh.sh\n")
        result, _ = self.load("zh")
        self.assertEqual(result.returncode, 1)

    def test_a_symlinked_language_file_is_refused(self):
        real = Path(self.temp.name) / "elsewhere.sh"
        shutil.copy(self.package / "lang/zh.sh", real)
        (self.package / "lang/zh.sh").unlink()
        (self.package / "lang/zh.sh").symlink_to(real)
        result, _ = self.load("zh")
        self.assertEqual(result.returncode, 1)

    def test_a_package_without_a_manifest_is_refused(self):
        (self.package / "SHA256SUMS").unlink()
        result, _ = self.load("en")
        self.assertEqual(result.returncode, 1)

    def test_the_refusal_names_the_language_folder(self):
        (self.package / "lang/en.sh").unlink()
        result, _ = self.load("en")
        self.assertEqual(result.returncode, 1)
        self.assertIn("STOP:", result.stderr)
        self.assertIn(str(self.package / "lang"), result.stderr)
        self.assertIn("re-download", result.stderr)


class IntegrityStep(unittest.TestCase):
    def check(self, mutate=None):
        with tempfile.TemporaryDirectory() as temp:
            package = Path(temp) / "pkgroot"
            shutil.copytree(LANG_DIR, package / "lang")
            rows = "".join(f"{hashlib.sha256(p.read_bytes()).hexdigest()}  ./lang/{p.name}\n" for p in sorted((package / "lang").iterdir()))
            (package / "SHA256SUMS").write_text(rows)
            if mutate:
                mutate(package)
            script = ('set -u\nHERE="$1"\nmsg() { printf "%s %s" "$1" "${2:-}"; }\ndie() { echo "DIE $*"; exit 1; }\nok() { :; }\n'
                      + INTEGRITY_LOOP + 'echo PASSED\n')
            return subprocess.run(["/bin/bash", "-c", script, "install.sh", str(package)], env=CLEAN_ENV,
                                  capture_output=True, text=True, timeout=10).stdout

    def test_complete_listed_language_files_pass(self):
        self.assertIn("PASSED", self.check())

    def test_an_unlisted_language_file_stops_the_install(self):
        def unlist(package):
            lines = [l for l in (package / "SHA256SUMS").read_text().splitlines(True) if "lang/vi.sh" not in l]
            (package / "SHA256SUMS").write_text("".join(lines))
        out = self.check(unlist)
        self.assertIn("DIE LANG_FILE_UNCOVERED lang/vi.sh", out)
        self.assertNotIn("PASSED", out)

    def test_a_missing_language_file_stops_the_install(self):
        out = self.check(lambda package: (package / "lang/zh.sh").unlink())
        self.assertIn("DIE LANG_FILE_UNCOVERED lang/zh.sh", out)

    def test_a_symlinked_language_file_stops_the_install(self):
        def replace(package):
            (package / "lang/en.sh").rename(package / "real.sh")
            (package / "lang/en.sh").symlink_to("../real.sh")
        self.assertIn("DIE LANG_FILE_UNCOVERED lang/en.sh", self.check(replace))


class LauncherCarriesTheChoice(unittest.TestCase):
    def run_launcher(self, environment, arguments=()):
        with tempfile.TemporaryDirectory() as temp:
            folder = Path(temp)
            shutil.copy(INSTALL.parent / "Install.command", folder / "Install.command")
            (folder / "install.sh").write_text('printf "%s\\n" "$@"\n')
            fake_bin = folder / "bin"
            fake_bin.mkdir()
            (fake_bin / "sudo").write_text('#!/bin/bash\nshift 0\nexec "$@"\n')
            (fake_bin / "sudo").chmod(0o755)
            script = (folder / "Install.command").read_text().replace("/usr/bin/sudo", str(fake_bin / "sudo"))
            (folder / "Install.command").write_text(script)
            return subprocess.run(["/bin/bash", str(folder / "Install.command"), *arguments], env=dict(CLEAN_ENV, **environment),
                                  capture_output=True, text=True, timeout=10).stdout.splitlines()

    def test_the_environment_choice_becomes_a_flag_across_sudo(self):
        for code in ("en", "zh", "vi"):
            with self.subTest(language=code):
                self.assertIn(f"--lang={code}", self.run_launcher({"NULLMOTH_LANG": code}))

    def test_no_choice_adds_no_flag_so_the_installer_asks_once(self):
        self.assertFalse([a for a in self.run_launcher({}) if a.startswith("--lang")])

    def test_an_unknown_value_adds_no_flag(self):
        self.assertFalse([a for a in self.run_launcher({"NULLMOTH_LANG": "fr"}) if a.startswith("--lang")])

    def test_an_explicit_flag_is_passed_through(self):
        self.assertIn("--lang=vi", self.run_launcher({}, ["--lang=vi"]))


if __name__ == "__main__":
    unittest.main()
