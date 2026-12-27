import json
import os
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "apps", "dock"))
import usage  # noqa: E402


class UsageTest(unittest.TestCase):
    def setUp(self):
        self.home = tempfile.mkdtemp()

    def put(self, path, data):
        path = os.path.join(self.home, path)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w") as handle:
            json.dump(data, handle)

    def test_nothing_signed_in(self):
        self.assertFalse(usage.present(self.home))
        got = usage.read(self.home)
        self.assertIn("Not signed in", got["Claude"][1])
        self.assertEqual(usage.short(got["OpenCode"]), "–")

    def test_claude(self):
        self.put(".claude/.credentials.json", {"claudeAiOauth": {"accessToken": "t", "expiresAt": 4e12}})
        fetch = lambda url, token, headers: {"five_hour": {"utilization": 42.4, "resets_at": "2030-01-01T00:00:00Z"},
                                             "seven_day": {"utilization": 7}, "seven_day_sonnet": None}
        got = usage.claude(self.home, fetch)
        self.assertEqual([w[0] for w in got], ["Session", "Weekly"])
        self.assertEqual(usage.short((got, None)), "42%")

    def test_claude_run_out(self):
        self.put(".claude/.credentials.json", {"claudeAiOauth": {"accessToken": "t", "expiresAt": 1000}})
        with self.assertRaises(usage.Problem):
            usage.claude(self.home, lambda *a: self.fail("must not ask"))

    def test_opencode_go(self):
        self.put(".local/share/opencode/auth.json", {"opencode-go": {"type": "api", "key": "k"}, "openai": {"key": "no"}})
        asked = []

        def fetch(url, token, headers):
            asked.append((url, token))
            return {"usage": {"rolling": {"percent": 5, "resetsAt": 1900000000}, "weekly": {"percent": 120}}}

        got = usage.opencode(self.home, fetch)
        self.assertEqual(asked, [(usage.OPENCODE_URL, "k")])
        self.assertEqual([(w[0], w[1]) for w in got], [("Session", 5.0), ("Weekly", 100.0)])

    def test_resets(self):
        self.assertEqual(usage.resets(3600 + 120, now=0.1), "resets in 1 h 1 min")


if __name__ == "__main__":
    unittest.main()
