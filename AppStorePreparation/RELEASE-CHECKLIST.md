# Everywhere I've Walked — App Store preparation

Prepared 10 October 2026. This package is not an App Store submission.

## Changes prepared for the Xcode project

- Your chosen icon is installed as a 1024 × 1024 PNG without an alpha channel. Its original is preserved under IconAlternatives; a separately generated candidate is saved as GeneratedIconCandidate.png.
- PrivacyInfo.xcprivacy declares no app tracking, no off-device collected data and UserDefaults reason CA92.1 for the app's own map preference.
- Settings links to an in-app privacy policy and support email. Matching standalone privacy/support HTML files are ready to publish.
- The unused Playgrounds template has been replaced by a simple compatibility ContentView.
- The Info.plist declares ITSAppUsesNonExemptEncryption=false, based on the source audit showing only Apple system services and no custom encryption or third-party libraries. Reassess this if dependencies or data practices change.
- Release version/build remain 1.0/1, with the existing bundle ID and signing team. The app supports both iPhone and iPad on iOS/iPadOS 17.6+.

## App privacy answers to review

The current source audit found local SwiftData route storage, local UserDefaults map preferences, Core Location and MapKit, and explicit user-selected file export/import. It found no app backend, ad SDK, third-party analytics, accounts, advertising identifiers or custom network requests.

Based on this implementation, **Data Not Collected** is the proposed App Store privacy answer: Apple excludes on-device processing and data collected independently by Apple from developer disclosures. Verify the current binary and any future SDKs before submitting. Support email correspondence is described in the policy; the policy does not promise that the developer never receives user-supplied information.

The privacy manifest is separate from App Store Connect's privacy questionnaire. Verify the archive's generated Privacy Report and complete the questionnaire yourself.

Sources:
- https://developer.apple.com/app-store/app-privacy-details/
- https://developer.apple.com/documentation/technotes/tn3183-adding-required-reason-api-entries-to-your-privacy-manifest
- https://developer.apple.com/documentation/security/complying-with-encryption-export-regulations

## Remaining publication requirements

1. Review the icon candidate, listing and privacy policy. The policy assumes you handle support messages as described.
2. Publish privacy.html and support.html to public HTTPS URLs. Enter those URLs in App Store Connect. Add a link to the hosted policy in Settings once its URL is known; the app currently includes the full local policy.
3. Capture real app screenshots. Current Apple specifications list iPhone Dynamic Island medium-display screenshots and 13-inch iPad screenshots for apps supporting iPad. Accepted current iPhone portrait examples include 1179×2556 or 1206×2622; a large-display set can be scaled as documented. Check the live requirements in App Store Connect before uploading.
4. Run the physical-device checks below, including iPad layout because the target supports iPad.
5. In Xcode select Any iOS Device, then Product → Archive. Choose your signing team and resolve any provisioning issues. In Organizer, Validate App, inspect the Privacy Report and then Distribute App → App Store Connect when you are ready.
6. In App Store Connect create/select the app using the bundle ID, add listing metadata, screenshots, privacy/support URLs, contact details, privacy responses, age rating, export-compliance responses and pricing/availability.
7. Upload to TestFlight and test the processed build. Submit for App Review only after the outstanding checks pass. No upload, public-site publication or submission was performed in this task.

Screenshot source: https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications
Review requirements: https://developer.apple.com/app-store/review/

## Screenshot plan

Use a walk you are comfortable showing publicly, away from your home or sensitive locations. Take genuine screenshots from the app, with at least one per required device size. Suggested five-image story:

1. Exploration map with several finished routes — “Every walk stays on your map”.
2. Active walk showing trail, distance and time — “Record while you explore”.
3. A favourite route in orange — “Keep your favourite walks”.
4. Stats dashboard — “See your progress over time”.
5. Backup & Restore screen — “Take your walking history with you”.

Do not claim offline map downloads, steps, Apple Watch, HealthKit, cloud sync, street coverage or automatic restart after force-quit; those features are not implemented.

## Device and TestFlight checks still required

- First-launch permission accepted, denied and approximate location; no forced unnecessary permissions.
- Outdoor walk with screen locked for 10–15 minutes and while switching apps; check actual trail continuity and reasonable battery use.
- Pause, resume, Finish, force-quit recovery, save/relaunch and GPS-loss gaps.
- Export GPX into Files and open it in a compatible route app. Backup/restore on a separate test installation; duplicate restore adds zero walks. Keep your original installation/data safe.
- Favourite, filter, delete cancellation and confirmed delete with updated map/statistics.
- Privacy/support navigation and a configured email app or an alternative means of contacting the displayed address.
- VoiceOver, largest Dynamic Type sizes, dark/light modes, iPhone landscape and iPad layout.
- Long-walk/large-history performance. Persistence currently rewrites the complete walk payload per GPS batch, and the exploration map draws all saved points. These remain performance risks until tested with realistically large histories.

## Validation log

Source audits and the package checks were performed here. See the chat for the final Release device-build/archive result. A local unsigned archive is a compiler/package check, not a signed or App Store-validated upload. Genuine screenshots and physical-device background tests are not complete.
