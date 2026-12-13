# Puro

A SwiftUI starter for iPhone and iPad running iOS 18 or later. The app uses Swift 6 and the bundle ID `com.hanwei.puro`.

## Develop on Windows

Install [Git for Windows](https://git-scm.com/download/win) and a code editor. In PowerShell, clone the repository once.

```powershell
git clone https://github.com/nogiveme/Puro.git
cd Puro
code .
```

Edit `Puro/ContentView.swift` to change the first screen. Add app sources under `Puro/` and XCTest files under `PuroTests/`. Xcode synchronizes both folders automatically. The Windows Swift toolchain is optional and cannot compile SwiftUI or run the iOS simulator.

After editing, review your changes and push them. Authenticate with your GitHub account when prompted.

```powershell
git status
git add Puro PuroTests
git diff --cached
git commit -m "Update the home screen"
git push origin main
```

Open [Actions](https://github.com/nogiveme/Puro/actions/workflows/ios.yml) and select your commit. Each branch push, pull request or manual run builds the app and executes the tests on an available iPhone simulator on macOS. The runner selects the newest installed iOS runtime at or above 18. It does not guarantee testing on iOS 18 itself. On a Mac with Xcode, run `bash Scripts/test-ios.sh` or select an iOS 18 simulator and press Command-U.

The repository is public. Keep signing keys, provisioning profiles, passwords and API tokens out of Git.

## Set up Apple distribution once on a Mac

1. Sign in to Xcode with an active [Apple Developer Program](https://developer.apple.com/programs/) account. Open `Puro.xcodeproj` and choose the shared Puro scheme.
2. Under Signing & Capabilities, select your paid team for Puro and PuroTests. Keep automatic signing enabled. Confirm the app ID is available to your team. Commit and push the project settings to main before building in the cloud.
3. In Xcode, choose Product → Xcode Cloud → Create Workflow. Authorize access to nogiveme/Puro and select or create the iOS app record for `com.hanwei.puro`. Use an available App Store name and a unique SKU.
4. Configure an iOS Archive action for the Puro scheme with TestFlight distribution. Remove the default Branch Changes trigger to conserve compute hours. Under Tag Changes, select tags starting with `build-`. Run the initial build and review it in [App Store Connect](https://appstoreconnect.apple.com/).
5. In TestFlight, create an internal group, add your App Store Connect user and assign the processed build. Answer any export compliance questions. In the Xcode Cloud workflow, add a TestFlight Internal Testing post-action for that group for future builds.
6. Install TestFlight on your iPhone, accept the invitation, install Puro and verify it opens. Replace the placeholder P icon before a public release.

See Apple's [first workflow guide](https://developer.apple.com/documentation/xcode/configuring-your-first-xcode-cloud-workflow) and [start conditions](https://developer.apple.com/documentation/xcode/configuring-start-conditions).

## Send a tested commit to TestFlight from Windows

After Apple setup, wait for the green GitHub check on the commit you want. Confirm the commit below matches it, then push a fresh tag. Use a new number each time.

```powershell
git switch main
git pull --ff-only
git log -1 --oneline
git tag build-001
git push origin build-001
```

Follow the archive in App Store Connect → Xcode Cloud. A tag only triggers distribution after the Apple workflow is configured. GitHub Actions runs simulator checks only and never uploads to Apple.
