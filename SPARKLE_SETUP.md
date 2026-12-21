# CapCat — Sparkle 2 + GitHub Releases Setup

Everything except linking the Sparkle Swift Package inside Xcode is already configured and pushed to:
`https://github.com/Krittapony/CapCat`

## What is already done
- Public GitHub repo created and pushed: `Krittapony/CapCat`
- Sparkle 2.11.0 CLI tools downloaded to `.sparkle/bin/` (gitignored)
- EdDSA signing key pair generated and saved in macOS Keychain
- `CapCat/Info.plist` configured with:
  - `SUFeedURL`: `https://github.com/Krittapony/CapCat/releases/latest/download/appcast.xml`
  - `SUPublicEDKey`: `IpfqrR7/9c98yzQSOuq5bbtOL9g4cfzbW8A29xg2bi0=`
  - `SUEnableAutomaticChecks`: `true`
- `CapCat/UpdateController.swift` added (`#if canImport(Sparkle)` so it compiles safely before or after linking Sparkle)
- Wired into `CapCatApp.swift` (auto-starts updater), `SettingsView.swift` (Updates section), and `MenuBarPanel.swift` (Check for Updates button)
- Release script ready at `scripts/release.sh`

## Remaining 2 steps (requires Xcode)
Xcode is not currently installed on this Mac (only Command Line Tools). Once Xcode is installed:

1. **Link Sparkle 2 in Xcode**
   - Open `CapCat.xcodeproj` in Xcode
   - Go to **File -> Add Package Dependencies...**
   - Enter `https://github.com/sparkle-project/Sparkle` (Up to Next Major Version from `2.11.0`)
   - Add the **Sparkle** library to the **CapCat** target

2. **Build & publish a release**
   ```bash
   sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
   ./scripts/release.sh 1.1 2 "Fix bugs and enable auto-update"
   ```
   This builds, signs (with your existing `Apple Development` cert so Screen Recording permission is kept), zips, signs `appcast.xml`, commits the version bump, and publishes the GitHub Release.

## Notes
- **Back up your EdDSA private key** from Keychain (or export it with `.sparkle/bin/generate_keys -x <file>` and store it safely offline). Never commit it to Git.
- Always increment the build number (`CURRENT_PROJECT_VERSION`) on every release so Sparkle detects the new version.
- Always sign with the same `Apple Development` identity / Team ID so macOS keeps Screen Recording and Accessibility permissions after updating.
