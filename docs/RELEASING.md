# Releasing

`scripts/release.sh` builds, signs and notarizes CommandSnap, and creates the installer and the update feed in `dist/`. It publishes nothing.

## Set up once

1. **Certificate.** In Xcode, open **Settings › Accounts › Manage Certificates…**, click **+** and choose **Developer ID Application**. Only the Account Holder can create it.
2. **Notarization.** Create an app-specific password at [account.apple.com](https://account.apple.com), then save it in the keychain. The command asks for the password:

   ```sh
   xcrun notarytool store-credentials commandsnap --apple-id YOUR_APPLE_ID --team-id YOUR_TEAM_ID
   ```

3. **Update key.** Updates are signed with a private key that stays in your keychain. Create it and save the public part in the repository:

   ```sh
   swift package resolve
   .build/artifacts/sparkle/Sparkle/bin/generate_keys
   .build/artifacts/sparkle/Sparkle/bin/generate_keys -p > Resources/sparkle-public-key.txt
   ```

   > **Back up the private key** in a password manager: `generate_keys -x key.txt` exports it. Delete the file afterwards and never commit it. Keep the Developer ID certificate safe too: people with the app installed may not be able to update if you lose them.

## Each version

1. Change `CFBundleShortVersionString` in `Resources/Info.plist`.
2. Optionally, write what's new in `docs/releases/<version>.md`. It appears in the update window.
3. Commit, then run `scripts/release.sh`.
4. Install from the `.dmg` in `dist/` and check that it works.
5. Publish both files in a GitHub release tagged `v<version>`:

   ```sh
   gh release create v<version> dist/CommandSnap-<version>.dmg dist/appcast.xml
   ```

Installed apps read `appcast.xml` from the latest release, so publishing it is what offers the update to everyone. This only works while the repository is public, and not for releases marked as pre-release.

## Rehearse

`scripts/release.sh --rehearsal` follows the same steps with your development certificate and without notarization. It needs a throwaway key in `ED_KEY_FILE` and `PUBLIC_KEY`. `FEED_URL` and `DOWNLOAD_URL` can point to a local server.
