# Releasing

Releases are GitHub releases with four signed APKs, built by `tool/release.sh`.
The script builds and checks; publishing is done by hand.

## One-time setup

- **Release key** in `~/keys/wireless-remote.jks` (backup: Bitwarden note
  "Wireless Remote App release key").
- **`app/android/key.properties`** (git-ignored, `chmod 600`):

  ```properties
  storePassword=<password>
  keyPassword=<password>
  keyAlias=wireless-remote
  storeFile=/home/<user>/keys/wireless-remote.jks
  ```

  `storeFile` must be a full path (`~` and `$HOME` don't work).

## Each release

1. **Raise the version** in `app/pubspec.yaml`, e.g. `0.1.0+1` → `0.2.0+2`.
   - The part before `+` is the version users see (`0.2.0`).
   - The number after `+` must **always increase**, or Android refuses the
     update.
2. **Write the release notes:** copy the previous file in `release-notes/`
   to `release-notes/v<version>.md` and edit it. The download links contain
   the version twice (`/v0.1.0/` and `-0.1.0-`), so replace every old version
   number:
   ```bash
   cp release-notes/v0.1.0.md release-notes/v0.2.0.md
   sed -i 's/0\.1\.0/0.2.0/g' release-notes/v0.2.0.md
   ```
   `tool/release.sh` warns if the notes still link to another version.
3. **Build:**
   ```bash
   tool/release.sh
   ```
   It stops with an error if the release notes or `key.properties` are
   missing. It then:
   - builds the split APKs and the universal APK;
   - copies the four APKs to `apks-for-upload/v<version>/` (git-ignored) as
     `wireless-remote-<version>-<arch>.apk`;
   - writes `SHA256SUMS.txt`;
   - checks that every APK is signed with the release key (not the debug key)
     and has the right version code.
4. **Test** the arm64 APK on a phone:
   ```bash
   adb install -r apks-for-upload/v<version>/wireless-remote-<version>-arm64-v8a.apk
   ```
5. **Commit, tag, push:**
   ```bash
   git add -A && git commit -m "Release v<version>"
   git tag v<version>
   git push && git push origin v<version>
   ```
6. **Publish on GitHub:** Releases → Draft a new release:
   - tag `v<version>`, title `v<version>`;
   - description: paste `release-notes/v<version>.md`;
   - attach **every file** in `apks-for-upload/v<version>/` (4 APKs and
     `SHA256SUMS.txt`);
   - tick **Set as a pre-release** while the app is pre-1.0;
   - Publish.

## Good to know

- **All four APKs share one version code**
  (`force-version-code-ignoring-abi=true` in `app/android/gradle.properties`),
  so users can switch between the split and universal APKs without a
  downgrade error.
- **Gradle memory** is capped in `app/android/gradle.properties` (3 GB heap,
  4 workers), and the script stops the Gradle daemons when done, because the
  default settings can run this PC out of memory.
- **Play Store (future):** upload an App Bundle (`flutter build appbundle`), not
  APKs. When setting up Play App Signing, **upload this same key** as the app
  signing key, so Play installs and GitHub APKs can update each other.
