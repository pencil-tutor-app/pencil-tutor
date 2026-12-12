# TestFlight: from paying Apple to the app on an iPad

Everything that does not need the paid Apple account is done and checked on CI: app icon, privacy manifest, export compliance answer,
version and build numbers, a Release archive, and a workflow that signs and uploads. What is left is Edward's account and five
pastes. Written 2026-12-12. Menu names in App Store Connect move; these are what they were then.

## What is already in the repo

| piece | where |
|---|---|
| App icon, 1024 px, no transparency: the Smart Math owl hugging a pencil (two other options and how to swap: `docs/brand/app-icon-options/`) | `ios/PencilTutor/Assets.xcassets/AppIcon.appiconset/` |
| Privacy manifest: no tracking; UserDefaults reason CA92.1; data collected = the student code (User ID), usage counts (Product Interaction) and opt-in memory notes (Other User Content), all linked, all for app functionality only | `ios/PencilTutor/PrivacyInfo.xcprivacy` |
| Export compliance: `ITSAppUsesNonExemptEncryption = false` (only HTTPS and WebRTC's standard encryption), so App Store Connect does not ask on every build | `ios/project.yml` |
| Version 1.0.0; the build number is set per CI run (`run_number * 10 + run_attempt`), so every upload is higher than the last | `ios/project.yml`, `.github/workflows/testflight.yml` |
| Bundle id `com.edwardtran.penciltutor`, changeable without code (`APP_BUNDLE_ID`) | `ios/Config/Secrets.example.xcconfig` |
| The upload workflow: Release archive, bundle checks (`ios/Scripts/check_app_bundle.py`), Xcode cloud signing with an App Store Connect API key, upload. Without the key it is a dry run that stops before signing | `.github/workflows/testflight.yml` |
| One command that stores the key in GitHub without printing it | `ios/Scripts/set_testflight_secrets.sh` |

## Edward's steps

### 1. Pay and enrol (about 10 minutes, then Apple's wait)
developer.apple.com/programs/enroll, **Individual / Sole Proprietor**, with the Apple ID you want to own the app. US$99 a year, charged
in local currency: the Canadian App Store lists the Apple Developer app's membership at CA$118.99 plus tax (third-party price pages
read 2026-12-12; Apple's own page says only "99 USD, in local currency where available"). The App Store shows your legal name as the
seller. Apple verifies your identity; approval is often within a day or two but is not guaranteed.

### 2. Register the bundle id and create the app record (5 minutes)
1. developer.apple.com, Certificates, Identifiers & Profiles, Identifiers, plus, App IDs, App, bundle id `com.edwardtran.penciltutor`.
   **If it says the id is not available** (your free personal team used it for the cable installs), pick
   `com.edwardtran.penciltutor.app`, then: `gh variable set APP_BUNDLE_ID -R pencil-tutor-app/pencil-tutor --body com.edwardtran.penciltutor.app`
   and put `APP_BUNDLE_ID = com.edwardtran.penciltutor.app` in your local `ios/Config/Secrets.xcconfig`.
2. appstoreconnect.apple.com, Apps, plus, **New App**: iOS, name "Smart Tutor" (App Store names are unique; if taken, "Smart Tutor by Smart Math" or "Smart Tutor: Math Help". The Home Screen name stays "Smart Tutor" either way), language
   English (Canada), the bundle id from step 1, SKU `penciltutor-ios`, full access.

### 3. Create the API key (2 minutes)
App Store Connect, Users and Access, **Integrations**, App Store Connect API, Team Keys, plus. Name `github-testflight`, access
**Admin** (cloud signing needs Account Holder or Admin; Apple's cloud-managed certificates page). Download the `.p8` (Apple lets you
download it once). Copy the **Issuer ID** shown above the key list. Your **Team ID** is on developer.apple.com, Membership details.

### 4. Hand the key to GitHub (one command)
```sh
ios/Scripts/set_testflight_secrets.sh ~/Downloads/AuthKey_XXXXXXXXXX.p8 <issuer id> <team id>
```
It sets `ASC_KEY_P8`, `ASC_KEY_ID`, `ASC_ISSUER_ID`, `APPLE_TEAM_ID` and prints only sizes. Then delete the `.p8` from Downloads or
move it somewhere safe; GitHub keeps the only copy you need.

### 5. Upload
```sh
gh workflow run testflight.yml -R pencil-tutor-app/pencil-tutor --ref main
```
About 20 to 30 minutes on GitHub's free Mac runner, then 5 to 30 minutes of processing at Apple. The run's last line says which build
number went up. If it fails, the `testflight-logs` artifact holds `archive.log` and `upload.log`.

### 6. Put it on an iPad
- **You and up to 100 people on your team (no review):** App Store Connect, the app, TestFlight, Internal Testing, plus, a group,
  add yourself. Install the TestFlight app on the iPad, accept, install. Builds last 90 days.
- **Families and students (external testers, up to 10,000):** TestFlight, External Testing, a group, add the build. The first build
  of each version goes to Beta App Review (often about a day). It asks for the fields below. After approval, turn on a **public
  link** and send that; nobody needs to be added by email.

## Beta App Review fields (paste)

- **Beta app description:** Pencil Tutor is a maths tutor for iPad and Apple Pencil. A student works a problem by hand; when a
  finished line holds a mistake, the tutor circles it and says a short hint out loud, without giving the answer away. Students can
  ask it questions by voice, learn a new concept, or check their own homework.
- **What to test:** Pick a course, open a problem, write a line with a deliberate mistake using the Pencil and wait a few seconds.
  Tap the microphone to ask a question. Try "Learn something new" and "My own problem".
- **Feedback email / contact:** yours (Edward fills in; it is not written in this repo on purpose).
- **Sign-in required: yes.** The app opens on a code screen. Make a reviewer code and paste it in the review notes:
  `server/scripts/codes create` (see `docs/how-to-run.md`); disable it after approval with the same script. Once the free-launch
  branch is merged, the reviewer can also tap "Start free" and no code is needed.
- **Review notes:** The app needs an Apple Pencil for writing (a finger scrolls). Voice answers come from an AI and are labelled as
  such. iPad only.
- **Privacy policy URL:** `https://pencil-tutor.vercel.app/api/privacy`. **Before external testing**, fill in the contact email in
  `docs/privacy-policy.md` ("Edward to fill in a contact email before launch") and redeploy; the page still says DRAFT.

## App Store later (not needed for TestFlight)
Screenshots (iPad 13-inch, 2064 x 2752 or 2752 x 2064; the CI UI tests already save iPad screenshots in `ios-screenshots`), the App
Privacy questionnaire (answer it to match `PrivacyInfo.xcprivacy` above: User ID, Product Interaction, Other User Content, all
linked, app functionality, no tracking; audio and page pictures are sent for the request and not stored, which Apple does not count as
collected), age rating, and price **Free** (owner decision 2026-11-19, `docs/free-launch-plan.md` on the free-launch branch).

## Not verified
- The signed path (step 5 with real secrets) has never run: it needs the account. The dry run proves the Release archive and the
  bundle checks on CI only.
- Each CI upload may create a new Apple Development certificate on the runner (Xcode's automatic signing on a fresh machine). If
  Apple ever refuses with a certificate limit, revoke old "Apple Development" certificates created by the API key on
  developer.apple.com.
- The privacy manifest's data list is my reading of `docs/privacy-policy.md`; confirm it matches before the App Store questionnaire.
