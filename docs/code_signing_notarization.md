# macOS Code Signing & Notarization Guide

To distribute Pluck without macOS Gatekeeper warnings, releases are built as a **Universal binary (`arm64` + `x86_64`)**, **code-signed** with a Developer ID Application certificate (Hardened Runtime + entitlements), and **notarized** with Apple's Notary Service using an App Store Connect API Key.

The automated release workflow lives in [`.github/workflows/release.yml`](../.github/workflows/release.yml).

---

## Required GitHub Actions Secrets

| Secret Name | Value |
|---|---|
| `MACOS_CERTIFICATE` | Base64-encoded `.p12` export of your **Developer ID Application** certificate + private key |
| `MACOS_CERTIFICATE_PWD` | Password chosen when exporting the `.p12` file |
| `APPLE_API_KEY_P8` | Contents of the downloaded `AuthKey_<KEY_ID>.p8` file (raw PEM or base64) |
| `APPLE_API_KEY_ID` | 10-character Key ID from App Store Connect (e.g. `ABC1234DEF`) |
| `APPLE_API_ISSUER_ID` | UUID Issuer ID from the top of the App Store Connect Keys page |

---

## One-Time Setup

### 1. Export Your Developer ID Certificate (`.p12`)

1. Open **Keychain Access** on your Mac (`login` keychain -> **My Certificates**).
2. Expand **Developer ID Application: Your Name (TEAM_ID)** and confirm its private key is underneath.
3. Right-click the certificate -> **Export "Developer ID Application..."**.
4. Save to `/tmp/pluck-dev-id.p12` with format **Personal Information Exchange (.p12)**.
5. Enter a strong export password (save it for `MACOS_CERTIFICATE_PWD`).

### 2. Create an App Store Connect API Key (`.p8`)

1. Sign in to [App Store Connect](https://appstoreconnect.apple.com) -> **Users and Access** -> **Integrations** -> **App Store Connect API** -> **Team Keys**.
   - If you have never created a key, click **Request Access** first.
2. Click **+** (**Generate API Key**):
   - **Name**: `Pluck GitHub Releases`
   - **Access**: **Developer** (sufficient for `notarytool` notarization)
3. Click **Generate**.
4. Note the **Issuer ID** (UUID at the top of the table) and the new key's **Key ID** (10 characters).
5. Click **Download** next to the key to save `AuthKey_<KEY_ID>.p8` (Apple only lets you download it once).

### 3. Upload Secrets to GitHub

Using the GitHub CLI (`gh`):

```bash
# 1. Certificate (base64, single line) and password
base64 -i /tmp/pluck-dev-id.p12 | tr -d '\n' | gh secret set MACOS_CERTIFICATE
gh secret set MACOS_CERTIFICATE_PWD

# 2. App Store Connect API Key
gh secret set APPLE_API_KEY_P8 < ~/Downloads/AuthKey_<KEY_ID>.p8
gh secret set APPLE_API_KEY_ID --body "<KEY_ID>"
gh secret set APPLE_API_ISSUER_ID --body "<ISSUER_ID>"

# 3. Verify all 5 secrets are present
gh secret list

# 4. Delete temporary certificate export
rm -f /tmp/pluck-dev-id.p12
```

---

## Triggering a Release

### Standard Release (Recommended)

Run the helper script, which bumps `Pluck/Info.plist`, commits, tags `vX.Y.Z`, and pushes:

```bash
./scripts/release.sh
```

### Manual / Pre-Release via GitHub Actions

Trigger a pre-release test build from the CLI without creating a tag first:

```bash
gh workflow run release.yml -f version=v0.1.1-rc.1 -f prerelease=true
gh run watch
```

Tags containing a hyphen (e.g. `v0.1.1-rc.1`, `v0.2.0-beta.1`) are automatically marked as pre-releases.

---

## What the Release Workflow Verifies

Before publishing the GitHub Release, `.github/workflows/release.yml` enforces:

1. **Fail-fast secret check** — aborts immediately if any of the 5 secrets are missing (unless `allow_unsigned=true` is explicitly passed via `workflow_dispatch`).
2. **Swift 6 strict concurrency & TSan unit tests** (`make test`).
3. **Universal binary check** — `lipo -info` confirms both `arm64` and `x86_64`.
4. **Hardened Runtime & entitlements check** — verifies `Pluck.app` carries:
   - `com.apple.security.device.audio-input` (hardware audio interface capture)
   - `com.apple.security.cs.disable-library-validation` (loading 3rd-party Audio Units such as Line 6 Helix Native)
   - `com.apple.security.cs.allow-unsigned-executable-memory` (plugins using dynamic DSP code generation)
5. **Single-pass Apple Notarization + Stapling** — signs `Pluck.app` and `Pluck-<tag>.dmg`, submits the DMG once to `xcrun notarytool`, dumps `notarytool log` on failure, staples both the DMG and `.app`, and packages the stapled `.app` into `Pluck-<tag>.zip`.
6. **Gatekeeper & Ticket Validation** — runs `xcrun stapler validate` and `spctl --assess` on both `Pluck.app` and `Pluck-<tag>.dmg`, then writes `SHA256SUMS.txt`.
