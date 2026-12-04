# Releasing OpenSnap

Releases are built by [`.github/workflows/release.yml`](../.github/workflows/release.yml), which runs
[`scripts/release/package.sh`](../scripts/release/package.sh). The same script works locally.

## Cutting a release

1. Make sure `main` is green in CI.
2. Tag and push:

   ```bash
   git tag v0.2.0          # or v0.2.0-beta.1 for a pre-release
   git push origin v0.2.0
   ```

3. The **Release** workflow:
   - validates that signing and notarization secrets are configured (and fails fast if not),
   - runs the tests,
   - builds a universal (Apple Silicon + Intel) Release build,
   - signs it with your Developer ID Application certificate,
   - packages `OpenSnap-0.2.0.dmg` plus a `.sha256` file,
   - notarizes and staples the DMG with Apple,
   - publishes a GitHub Release with auto-generated notes. Tags containing `-` become pre-releases.

The version comes from the tag: `v1.2.0-beta.1` gives `CFBundleShortVersionString` 1.2.0 and a file
named `OpenSnap-1.2.0-beta.1.dmg`. `CFBundleVersion` is the workflow run number, so it always
increases. `MARKETING_VERSION` in `project.yml` is only the default for local and CI builds.

**Dry run:** go to Actions › Release › Run workflow and enter a version. The DMG is built and
uploaded as a workflow artifact, but nothing is published.

**Every push** also produces an ad-hoc-signed DMG artifact from the CI workflow. You can use it to
try out a branch.

## Signing & notarization (required for GitHub Releases)

The **Release** workflow requires signing and notarization secrets and fails fast if they are missing
or incomplete (while CI branch builds and local `make release` still default to ad-hoc unsigned
builds unless signing options are provided). Without Developer ID signing and Apple notarization:

- Gatekeeper blocks the first launch. The user has to go to System Settings › Privacy & Security ›
  Open Anyway, or run `xattr -dr com.apple.quarantine /Applications/OpenSnap.app`.
- macOS asks for Screen Recording permission again after every update.

Signing and notarizing fixes both. You need a paid Apple Developer Program membership.

### 1. Developer ID certificate

1. In Xcode › Settings › Accounts › Manage Certificates, add a **Developer ID Application**
   certificate. Or create one at developer.apple.com › Certificates.
2. In Keychain Access, export it **with its private key** as `certificate.p12` and set a password.
3. Add these repository secrets (Settings › Secrets and variables › Actions):

   | Secret | Value |
   |---|---|
   | `MACOS_CERTIFICATE_P12_BASE64` | output of `base64 -i certificate.p12 \| pbcopy` |
   | `MACOS_CERTIFICATE_PASSWORD` | the export password |

### 2. Notarization credentials (pick one)

**App Store Connect API key (recommended).** In App Store Connect › Users and Access ›
Integrations › Team Keys, create a key with the *Developer* role and download the `.p8` file.

| Secret | Value |
|---|---|
| `NOTARY_API_KEY_P8` | contents of `AuthKey_XXXXXXXXXX.p8` |
| `NOTARY_API_KEY_ID` | the key ID |
| `NOTARY_API_ISSUER_ID` | the issuer ID shown above the keys list |

**Apple ID.** Create an app-specific password at account.apple.com.

| Secret | Value |
|---|---|
| `NOTARY_APPLE_ID` | your Apple ID email |
| `NOTARY_PASSWORD` | the app-specific password |
| `NOTARY_TEAM_ID` | your 10-character team ID |

## Building a release locally

```bash
make release                                   # ad-hoc signed, version from project.yml
make release VERSION=0.2.0 \
  SIGNING_IDENTITY="Developer ID Application: Your Name (TEAMID)" \
  NOTARY_KEYCHAIN_PROFILE=opensnap             # signed + notarized
```

To create the keychain profile once:

```bash
xcrun notarytool store-credentials opensnap --apple-id you@example.com --team-id TEAMID
```

Output goes to `build/release/`.

## Not done yet

- Sparkle auto-updates (needs an appcast and a signed ZIP alongside the DMG).
- A custom DMG background and window layout.
