# App Store package

This folder holds draft App Store Connect text and policy documents. Nothing
here is uploaded automatically.

## Files

- `metadata/en-US/description.txt` — full description
- `metadata/en-US/subtitle.txt` — subtitle (30 character limit)
- `metadata/en-US/promotional_text.txt` — promotional text (170 character limit)
- `metadata/en-US/keywords.txt` — keywords (100 character limit)
- `metadata/en-US/release_notes.txt` — release notes
- `PRIVACY_POLICY.md` — draft privacy policy
- `SUPPORT.md` — draft support page

## Still needed before upload

- [ ] Public privacy policy URL and support URL (host the drafts in this folder
      and replace the contact placeholder).
- [ ] App Store screenshots for iPhone (6.9-inch or 6.5-inch), iPad (13-inch),
      and Mac. The current `Screenshots/` folder has phone captures only.
- [ ] App icon is present (`App/Resources/Assets.xcassets/AppIcon.appiconset`).
      Review it in App Store Connect.
- [ ] Developer portal: register bundle IDs and enable App Groups, iCloud
      (CloudKit), WeatherKit, and Live Activities for `com.steve.assistant`,
      `com.steve.assistant.widgets`, and `com.steve.assistant.liveactivity`.
- [ ] In Xcode: sign in with the developer account, register the Mac, create
      provisioning profiles, then archive for iOS and macOS with automatic
      signing.
- [ ] Validate the archives in Xcode Organizer and upload to TestFlight.

## App Store Connect fields

| Field | Value |
| :--- | :--- |
| Bundle ID | `com.steve.assistant` |
| Primary category | Productivity |
| Age rating | No user-generated content, no ads, no account system |
| Encryption | `ITSAppUsesNonExemptEncryption = false` (standard HTTPS only) |
| Privacy questionnaire | No tracking, no data collected by the developer; optional BYOK cloud requests go to the endpoint the user configures |
