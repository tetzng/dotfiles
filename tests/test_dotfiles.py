from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


class ConfigurationCheck(unittest.TestCase):
    def setUp(self):
        root = Path(__file__).resolve().parents[1]
        checkout = tempfile.TemporaryDirectory()
        self.addCleanup(checkout.cleanup)
        self.cwd = Path(checkout.name)
        for name in ("dotfiles", "Brewfile", ".config/git/config",
                     ".config/jj/config.toml", ".config/mise/config.toml"):
            (self.cwd / name).parent.mkdir(parents=True, exist_ok=True)
            shutil.copy(root / name, self.cwd / name)
        self.git("init", "-q")

    def git(self, *args):
        subprocess.run(["git", *args], cwd=self.cwd, check=True)

    def check(self):
        return subprocess.run(["./dotfiles", "check"], cwd=self.cwd,
                              text=True, capture_output=True)

    def test_valid_inventory(self):
        result = self.check()
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_private_configuration(self):
        for name, line in (("local.fish", "if test private-value"),
                           ("local.toml", "[private-value"),
                           ("local.yml", "private-value: [")):
            with self.subTest(name=name):
                path = self.cwd / name
                path.write_text(line)
                self.git("add", name)
                result = self.check()
                path.write_text("")
                self.assertNotEqual(result.returncode, 0)
                self.assertNotIn("private-value", result.stderr + result.stdout)
                self.assertIn(name, result.stderr)

    def test_missing_go_entries(self):
        path = self.cwd / "Brewfile"
        path.write_text("".join(line for line in path.read_text().splitlines(True)
                                if not line.startswith('go "')))
        self.assertIn("Missing go entries", self.check().stderr)

    def test_identity_mismatch(self):
        path = self.cwd / ".config/jj/config.toml"
        path.write_text(path.read_text().replace("@users.noreply.github.com", "@example.test"))
        result = self.check()
        self.assertNotEqual(result.returncode, 0)
        self.assertNotIn("@example.test", result.stderr)


if __name__ == "__main__":
    unittest.main()
