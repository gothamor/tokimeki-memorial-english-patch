"""tools/release/sign_update.py: Ed25519 against RFC 8032, and the update
manifest's signing and checking (the app's side is app/tests/update_test.jai)."""

import os
import sys
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "tools", "release"))
import sign_update as su  # noqa: E402

RFC_SEED = bytes.fromhex("9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60")
RFC_PUB = "d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a"
RFC_SIG = ("e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e065"
           "224901555fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b")


class Ed25519Test(unittest.TestCase):
    def test_rfc8032_test1(self):
        self.assertEqual(su.public_key(RFC_SEED).hex(), RFC_PUB)
        self.assertEqual(su.sign(RFC_SEED, b"").hex(), RFC_SIG)
        self.assertTrue(su.verify(bytes.fromhex(RFC_PUB), b"", bytes.fromhex(RFC_SIG)))

    def test_refuses_changes(self):
        seed = bytes([7]) * 32
        pub = su.public_key(seed)
        sig = su.sign(seed, b"hello")
        self.assertTrue(su.verify(pub, b"hello", sig))
        self.assertFalse(su.verify(pub, b"hellp", sig))
        bad = bytearray(sig)
        bad[40] ^= 1
        self.assertFalse(su.verify(pub, b"hello", bytes(bad)))
        # S + L: the same point, a second signature.
        s = int.from_bytes(sig[32:], "little") + su.Q
        self.assertFalse(su.verify(pub, b"hello", sig[:32] + s.to_bytes(32, "little")))


class ManifestTest(unittest.TestCase):
    def test_round_trip(self):
        seed = bytes([0x42]) * 32
        text = su.manifest_text("1.2", "v1.2", {"windows-x64": ("TokimekiPatcher.exe", 100, "ab" * 32)})
        signed = su.signed_manifest(text, seed).encode()
        ok, _ = su.check_manifest(signed, su.public_key(seed))
        self.assertTrue(ok)
        ok, _ = su.check_manifest(signed.replace(b"version=1.2", b"version=1.3"), su.public_key(seed))
        self.assertFalse(ok)
        ok, _ = su.check_manifest(signed, su.app_public_key())
        self.assertFalse(ok, "a test key's manifest must not pass with the release key")

    def test_unsafe_names_refused(self):
        with self.assertRaises(SystemExit):
            su.manifest_text("1.2", "v1.2", {"windows-x64": ("../evil.exe", 1, "ab" * 32)})

    def test_app_key_is_present(self):
        self.assertEqual(len(su.app_public_key()), 32)


if __name__ == "__main__":
    unittest.main()
