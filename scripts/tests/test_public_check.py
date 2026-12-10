"""Tests for scripts/public-check.sh, on repositories made for them: python3 -I -m unittest discover -s scripts/tests"""
import os
import subprocess
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parent.parent / "public-check.sh"
NOREPLY = "1+someone@users.noreply.github.com"
ZERO = "0" * 40


class Repo:
    """A repository of its own, with nothing of this computer's git configuration."""

    def __init__(self, folder):
        self.folder = Path(folder)
        self.env = {"PATH": os.environ["PATH"], "HOME": str(folder), "GIT_CONFIG_NOSYSTEM": "1"}
        self.git("init", "-q", "-b", "main")

    def git(self, *args, stdin=None):
        done = subprocess.run(["git", *args], cwd=self.folder, env=self.env, capture_output=True, text=True,
                              input=stdin, check=True)
        return done.stdout.strip()

    def commit(self, path="README.md", text="hello\n", message="docs: a line", email=NOREPLY):
        file = self.folder / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(text)
        self.git("add", "-A")
        self.git("-c", "user.name=Someone", "-c", f"user.email={email}", "commit", "-q", "-m", message)
        return self.git("rev-parse", "HEAD")

    def check(self, *args, script=SCRIPT, stdin=None):
        done = subprocess.run([str(script), *args], cwd=self.folder, env=self.env, capture_output=True, text=True,
                              input=stdin, timeout=60)
        return done.returncode, done.stdout + done.stderr


class PublicCheck(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.repo = Repo(folder.name)

    def test_commits_with_nothing_private_pass(self):
        self.repo.commit(message="docs: a line\n\nCo-Authored-By: Claude <noreply@anthropic.com>")
        self.repo.commit("wrangler.jsonc", '{ "name": "relay" }\n')
        self.assertEqual(self.repo.check(), (0, ""))

    def test_a_private_email_is_refused(self):
        self.repo.commit(email="someone@example.org")
        status, out = self.repo.check()
        self.assertEqual(status, 1, out)
        self.assertIn("someone@example.org isn't a GitHub noreply address", out)

    def test_a_claude_session_trailer_is_refused(self):
        self.repo.commit(message="docs: a line\n\nClaude-Session: https://claude.ai/code/session_01abc")
        status, out = self.repo.check()
        self.assertEqual(status, 1, out)
        self.assertIn("the message links claude.ai", out)

    def test_a_file_under_docs_superpowers_is_refused(self):
        self.repo.commit("docs/superpowers/specs/a-design.md")
        status, out = self.repo.check()
        self.assertEqual(status, 1, out)
        self.assertIn("docs/superpowers/specs/a-design.md is under docs/superpowers/", out)

    def test_taking_a_file_out_of_docs_superpowers_passes(self):
        added = self.repo.commit("docs/superpowers/specs/a-design.md")
        self.repo.git("rm", "-q", "docs/superpowers/specs/a-design.md")
        self.repo.commit(message="chore: working notes out")
        self.assertEqual(self.repo.check(f"{added}..HEAD"), (0, ""))

    def test_a_cloudflare_account_id_is_refused(self):
        # Spelled in two parts: whole, this line would be refused in this repository too.
        self.repo.commit("wrangler.jsonc", '{ "account' + '_id": "0123456789abcdef0123456789abcdef" }\n')
        status, out = self.repo.check()
        self.assertEqual(status, 1, out)
        self.assertIn("adds a Cloudflare account id", out)

    def test_only_the_named_commits_are_checked(self):
        old = self.repo.commit(email="someone@example.org")
        self.repo.commit(text="more\n")
        self.assertEqual(self.repo.check(f"{old}..HEAD"), (0, ""))

    def test_installed_it_is_the_pre_push_hook_and_checks_what_a_push_adds(self):
        old = self.repo.commit(email="someone@example.org")
        status, out = self.repo.check("--install")
        self.assertEqual(status, 0, out)
        hook = self.repo.folder / ".git" / "hooks" / "pre-push"
        self.assertTrue(os.access(hook, os.X_OK))

        # What the remote already has isn't the push's to answer for.
        new = self.repo.commit(text="more\n")
        self.assertEqual(self.repo.check("origin", script=hook, stdin=f"refs/heads/main {new} refs/heads/main {old}\n"),
                         (0, ""))
        # A new branch brings every commit no branch of the remote has.
        status, out = self.repo.check("origin", script=hook, stdin=f"refs/heads/main {new} refs/heads/main {ZERO}\n")
        self.assertEqual(status, 1, out)
        self.assertIn("someone@example.org", out)
        # A deleted branch publishes nothing.
        self.assertEqual(self.repo.check("origin", script=hook, stdin=f"(delete) {ZERO} refs/heads/main {old}\n"),
                         (0, ""))


if __name__ == "__main__":
    unittest.main()
