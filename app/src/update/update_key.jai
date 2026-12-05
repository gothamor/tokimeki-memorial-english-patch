// The public half of the key that signs update manifests (update.jai,
// tools/release/sign_update.py). The private half is the release
// signer's own file (~/.tokimeki-release/update-signing-key), never in
// this repository or on GitHub. Made 2026-12-05.
//
// Changing it means copies with the old key never accept another update:
// they have to be updated by hand once.

UPDATE_PUBLIC_KEY_HEX :: "77cbda55d6e2187275edb681e9a7cd2ef2c2f84f9251f3d59d6c6d65bc325676";
