# App Store submission

Everything needed to put the iOS app on the App Store, written so a submission
can be assembled from this directory without inventing facts about the app.

The app is **live on the App Store**:
[PulsHealth](https://apps.apple.com/us/app/pulshealth/id6757657354) (free,
Health & Fitness, bundle ID `com.pulsHealth.PulsHealth`). What shipped,
and when, is the [Release record](#release-record) at the bottom.

| Document | What it is |
|---|---|
| [`2.1-copy.md`](2.1-copy.md) | Approved 2.1 copy and the five-card advertising campaign; preparation, not a submission record. |
| [`2.5-copy.md`](2.5-copy.md) | Connections / Data requests release copy and acceptance focus for 2.5 (34); uploaded to internal TestFlight, not submitted for App Store review. |
| [`2.4-copy.md`](2.4-copy.md) | Release notes and reviewer walkthrough for the replacement 2.4 (33) submission. |
| [`2.3-copy.md`](2.3-copy.md) | Prepared 2.3 release notes and updated first-sync review instructions; no upload or submission implied. |
| [`2.2-copy.md`](2.2-copy.md) | Prepared Free/Pro description, What's New and reviewer walkthrough for the 2.2 candidate; acceptance and submission remain separate. |
| [`concepts/review.html`](concepts/review.html) | Offline review gallery: three visual directions, 15 advertising cards, and saved selections. See [`concepts/README.md`](concepts/README.md) for sources and rebuild instructions. |
| [`subscriptions.md`](subscriptions.md) | Pro product IDs, US prices, feature limits and release acceptance gates; source preparation only. |
| [`listing.md`](listing.md) | The App Store Connect record: name, subtitle, promotional text, description, keywords, URLs, category, age-rating answers, the App Privacy answer ("Data Linked to You" since 2026-10-02) and its reasoning, and what to do about screenshots. |
| [`review-notes.md`](review-notes.md) | The App Review Information → Notes text, ready to paste once its placeholders are filled in (a demo account on the PulsHealth database, and optionally the review backend), plus prepared answers for the questions this app invites. |
| [`review-backend.md`](review-backend.md) | How to stand up the throwaway public server for the notes' optional your-own-database block, and how to tear it down afterwards. |
| [`crash-diagnostics.md`](crash-diagnostics.md) | Find Apple's crash stacks, preserve matching symbols, and verify a crash fix before release. |
| [`../privacy-policy.md`](../privacy-policy.md) | The privacy policy, served at `https://pulshealth.com/privacy` by `site/`. |

They cover **STORE-1**, **STORE-2**, **STORE-3** and **STORE-5** from
[`docs/open-source-plan.md`](../open-source-plan.md).

## The one-sentence version

PulsHealth sends the user's health data to a server the *user* runs — or, on
request, writes it to files the user saves or sends themselves; for those
people the developer receives nothing. The one exception is people who use
the developer's own database and viewer, by invitation or an approved
request — which the app offers on Sync → Database as the **PulsHealth
database**, reached by signing in to its one fixed address
(`PulsHealth/Sources/PulsHealthDatabase.swift`) — and
that is why App Privacy declares data linked to the user (see `listing.md`).
Every document here is an application of those facts, and every claim in
them is checkable against the source in this repository.

## Hosted operating procedures

[The hosted operations runbook](../hosted-operations.md) defines the deletion,
backup, restore and incident process. Hosting retains operator access; do not
claim end-to-end encryption. On 2026-10-10 the maintainer directed release
to proceed on the assumption that enrollment is appropriate under Apple
guideline 5.1.1(ix); no independent enrollment verification is recorded.

## Candidate evidence

The checked items below are the historical 2.0 (21) submission record, not
acceptance for a later build. Start each new candidate with the
[release-evidence workflow](../../CONTRIBUTING.md#task-status-and-release-evidence).
Record its source, version/build, exported IPA hash, matching dSYMs and test
references in one private candidate record. Recheck App Store Connect for
accepted build numbers before choosing the next one.

Keep automated, signed-simulator, physical-device and maintainer-confirmed
results separate. Device acceptance applies to the named artifact and checks;
it does not certify untested recovery, receiver compatibility or restore paths.
Record upload, submission and Apple release separately, with their own evidence.

## Submission checklist

Before a broad hosted rollout, deploy and verify per-account reporting time
zones as described in [the release review](../release-readiness-2026-10-08.md).
Verify a newly approved account in a different phone time zone, an existing
account’s explicit zone setting, and the distinction between raw daily grouping
and activity rings/aggregates recorded in the phone’s calendar.

Work top to bottom. Items marked **maintainer only** need the Apple Developer
account, the signing team, a real device or personal contact details.

### Build and upload

- [x] Prepare `MARKETING_VERSION` 2.0 and `CURRENT_PROJECT_VERSION` 21 in
      `PulsHealth/project.yml`. The crash-fixed replacement candidate is 2.0 (21).
      App Store Connect accepted the earlier 2.0 (20) on 2026-10-08; it predates
      the histogram fix and was replaced by build 21 in the submission draft. Recheck accepted builds before uploading; never
      reuse a build number App Store Connect has accepted.
- [x] `cd PulsHealth && xcodegen` — the Xcode project is generated and
      untracked — with `DEVELOPMENT_TEAM` in `Config/Local.xcconfig`.
- [x] **maintainer only** — Archive and upload the replacement with signed-in Xcode
      (2.0 (21) uploaded successfully on 2026-10-10):
      ```bash
      xcodebuild archive -project PulsHealth.xcodeproj -scheme PulsHealth \
        -destination 'generic/platform=iOS' \
        -archivePath "$SCRATCH/PulsHealth.xcarchive" -allowProvisioningUpdates
      xcodebuild -exportArchive -archivePath "$SCRATCH/PulsHealth.xcarchive" \
        -exportOptionsPlist "$SCRATCH/ExportOptions.plist" -allowProvisioningUpdates
      ```
      `ExportOptions.plist` sets method `app-store-connect`, destination
      `upload`, signing style `automatic` and the `teamID`; it holds the Team
      ID, so it never goes in the repository. `ITSAppUsesNonExemptEncryption`
      is `false` in `Info.plist`, so there is no export-compliance
      questionnaire.
- [x] Generate and verify the replacement archive privacy report
      (Xcode aggregate report verified on 2026-10-10): the app and the
      `PulsHealthSync` package each ship a `PrivacyInfo.xcprivacy` declaring no
      tracking and `UserDefaults` / `CA92.1`. The app's lists the eleven collected
      data types of `listing.md` § App Privacy; the package's lists none.
- [x] **maintainer only** — Run the prepared TestFlight build on a real device
      (maintainer confirmed physical-device acceptance on 2026-10-10),
      installed over the store version, for a few days. Background delivery,
      continued processing and an upgrade's first sync only show up there.
- [x] Add the build to the [Release record](#release-record).

### Listing and privacy policy

- [x] Re-read [`../privacy-policy.md`](../privacy-policy.md) against the
      build. It is a factual claim about the binary: any change to where data
      goes, what is stored or what is read lands there too, and the site is
      deployed (`scripts/deploy-site.sh`) before submitting, because App Review
      reads the live `/privacy`.
- [x] Update [`listing.md`](listing.md) for what changed — description,
      promotional text, keywords, What's New — check the bracketed counts, and
      paste.
- [x] Age rating and App Privacy are answered as tabulated in `listing.md`
      (calculated 13+, or 12+ before OS 26, with regional exceptions; eleven data types,
      App Functionality, not tracking).
      App Privacy is per app, not per version. All eleven types were published
      in App Store Connect on 2026-10-08; the local manifest alone does not
      update the live label. Recheck only if the data collection changes.
- [x] Accounts-aware promotional text, description and final What's New saved
      in App Store Connect for the 2.0 submission.
- [ ] After approval, recheck hosted-account wording on `site/src/app/about/page.tsx`,
      `site/src/app/page.tsx` and `site/src/lib/faq.ts`, and publish any required
      changes. Store approval is still pending.

### Screenshots

- [x] Retake the set if the screens changed, in the order
      [`listing.md`](listing.md) § Screenshots gives. Never ship simulator
      shots of Explore, a Type page, Sync or background activity **without the
      demo fixtures**: with no Health data behind them every count is zero,
      which misrepresents the app.
- [x] Keep the four images in the root `README.md` (`docs/images/app/`,
      native captures displayed at 200 px) in step with the store set.

### Review backend

- [x] **maintainer only** — Create the demo account on the PulsHealth
      database as a self-service account (Create Account on `/signup`,
      approve it on `/admin`, choose its password from the invite). It must
      be pre-approved: a new sign-up lands on the waitlist, so a reviewer
      cannot create a working account. Put
      its email and password in App Store Connect's sign-in fields
      ([`review-notes.md`](review-notes.md) § Before you submit).
- [x] Optional backend omitted from the saved reviewer notes; no throwaway
      instance is required. If adding the YOUR OWN DATABASE block: stand up the
      throwaway instance following [`review-backend.md`](review-backend.md),
      and verify it from off-network (`/healthz` and `/v1/capabilities`).
      Without it, delete that block from the notes.
- [x] Device acceptance confirmed by the maintainer on 2026-10-10; reviewer
      login and account-management access independently rechecked over public HTTPS.
- [x] Fill the placeholders and paste the notes block. Keep the filled-in
      copy out of the repository — it holds a live password and token.
- [x] **maintainer only** — App Review contact details (name, phone, e-mail)
      are personal and deliberately absent from this repository.

### Release gates for accounts and Data Requests

See [the release-readiness report](../release-readiness-2026-10-08.md) for
verification evidence and remaining findings. The maintainer confirmed device
and email acceptance on 2026-10-10. Checked items distinguish that confirmation
from automated and live synthetic evidence:

- [x] Verify the deployed automatic account deletion end to end with a disposable
      approved account and an invited personal account. Confirm access stops,
      the private receipt reaches completed, and no health/profile/account rows
      remain. Verify the independent deletion ledger survives database restore
      and prevents deleted users from reappearing. Protected default/admin/demo
      users must remain protected. Check the hosted backup-retention setting,
      oldest archive and offsite copies before publishing a retention deadline.
      Apple requires whole-account deletion and clear disclosure if completion
      takes time: [account deletion guidance](https://developer.apple.com/help/app-review/guideline-reference/5-1-1-account-deletion).
- [x] Publish the eleven-type App Privacy declaration in `listing.md`, including
      Precise Location, Other User Content, the conservative Sensitive Info
      disclosure, Product Interaction and Other Diagnostic Data. App Store Connect
      confirmed publication on 2026-10-08, with all eleven types linked and used
      only for App Functionality, not tracking.
- [x] Verify Xcode’s aggregate archive privacy report against the published label;
      the published label does not replace this binary check.
- [x] Verify the hosted signup, approval email, password setup/reset, in-app
      pairing, sync, account management and deletion on the release build.
      Device and email acceptance was confirmed by the maintainer on 2026-10-10;
      backend verification is recorded in the hosted follow-up.
- [x] Fill approved reviewer credentials and verify them from an off-network
      device; exercise an empty Health library and a small synthetic fixture.
- [x] Exercise Data Requests end to end (accepted by the maintainer as part of
      physical-device acceptance on 2026-10-10): link/QR, review, share, compatible
      HTTPS delivery, partial export, timeout/manual retry and cancellation.
      Supply a disposable receiver and instructions if direct delivery is
      included in the review walkthrough. Do not frame this as an approved
      research enrollment or consent workflow.
- [x] Verify live support/privacy/account URLs and deploy the updated privacy
      policy before review. Recheck screenshot accuracy on iPhone and iPad.
- [x] Measure the final pasted description and reviewer notes after replacing
      placeholders; each must fit 4,000 characters.
- [x] Record TestFlight upgrade/device/background acceptance (maintainer
      confirmation, 2026-10-10).
- [x] Verify and record the replacement archive version/build before selecting
      it in App Store Connect. Build 21 processed successfully and is selected.

### Submit

- [x] Attach the build, choose the release option and submit. Build 21 is
      Waiting for Review as of 2026-10-10, with automatic release after approval. Expect
      questions about the external database and `NSAllowsLocalNetworking`;
      the notes answer both.

### After approval

- [ ] Disable and purge the demo account on `/admin`, and tear the review
      instance down if there was one, volume and DNS record included
      ([`review-backend.md`](review-backend.md) § 6).
- [ ] Add the release to the [Release record](#release-record), and update
      `CLAUDE.md`'s "shipped software" bullet and `docs/roadmap.md`.

## Keeping these documents true

They make specific factual claims about the binary. When any of the following
changes, revisit them in the same pull request:

| If this changes | Revisit |
|---|---|
| Where data is sent, or any new outbound request | `privacy-policy.md`, `listing.md` (App Privacy), `review-notes.md` |
| A new dependency of any kind | `privacy-policy.md`, `listing.md` — "zero third-party dependencies" stops being true |
| A new permission or usage string | `privacy-policy.md`, `review-notes.md`, `PrivacyInfo.xcprivacy` |
| A URL scheme, or any other way another app or a web page can hand the app input (today: `puls://pair`, confirmed before it fills anything, and the PulsHealth database's sign-in sheet, which returns the same kind of code to the screen that opened it) | `privacy-policy.md` (how the server URL gets into the app), `review-notes.md` (URL SCHEME), `listing.md` (the "Unrestricted web access" row) |
| What is stored on the device, or where (today: sync state — including whether its database came from the PulsHealth sign-in — logs, four preferences, a staged export, and per-type analysis summaries) | `privacy-policy.md` § What stays on the device, `SECURITY.md`, the site's `/privacy` glance card |
| The on-device export: where files are staged, when the app deletes them (launch, new export, Delete Export, a completed share), what identity they carry, which share activities are offered | `privacy-policy.md` § Exports, `SECURITY.md`, the site's `/privacy` glance card, `review-notes.md` (WITHOUT A SERVER, HEALTHKIT), `listing.md` (description, App Privacy point 2) |
| The first-run flow's steps | `review-notes.md` — the reviewer walkthrough is step-by-step |
| `ServerURLValidation`'s rules | `review-notes.md` — the ATS justification quotes them |
| Anything about HealthKit write access | everything; read-only is the load-bearing claim |
| The maintainer's viewer instance: who may join (invitation, or an approved access request since 2026-10-02), what it stores, who carries its traffic (Cloudflare) | `privacy-policy.md` § If you use the developer's viewer, the site's `/privacy` glance card, `listing.md` (App Privacy table and point 1), `PulsHealth/PrivacyInfo.xcprivacy` |
| The app's PulsHealth database option: its address (`PulsHealthDatabase.viewerURL`), the sign-in sheet, what the screen links to, account deletion | `privacy-policy.md` (short version, § Where it goes, § If you use the developer's viewer — keep that heading, the app links to its anchor), `listing.md` (description, App Privacy point 1, "Unrestricted web access", Sign in with Apple, Demo account), `review-notes.md` (demo account, steps, ACCOUNT DELETION), `SECURITY.md`, the site's `/privacy` glance card |
| What ships to the store | [Release record](#release-record) — these documents describe the shipped binary, not whatever `main` happens to be |

## Release record

### 2.5 (38) internal TestFlight (2026-12-02)

Apple confirmed tester availability for the signed archive from
`d737d54781053de0ffd12744722e7877057ef209`. It includes partial workout
stream reads (#481) and retirement of iPhone medication collection (#482).
The [candidate iOS checks](https://github.com/PulsHealth/pulshealth/actions/runs/47003495093)
passed on Xcode 26.5 and 27.0. The verified IPA hash, matching dSYM and upload
receipt are retained privately. A physical-device sync delivered 71 heart-rate
points linked to the test workout. On 2026-12-03, App Store Connect confirmed
submission of 2.5 (38) and showed Waiting for Review. Manual release is selected.

### 2.5 (37) internal TestFlight (2026-12-01)

Build number bump for the internal TestFlight candidate containing the enhanced
workout permission fix (#473). Automatic device signing was verified in Debug
and Release, along with the archive signature, exported version and bundle
identity, and the matching dSYM. The App Store Connect upload succeeded. Never
merged on its own; recorded here from #476, which this record supersedes.

### 2.5 (36) internal TestFlight (2026-11-16)

Built from clean committed source `14507f1` atop merged `main` revision
`3489915`. The only code difference from the tested merge candidate is build
number 36. Xcode 26.5 and 27.0 validation passed in run 44019167045; full CI
passed in run 44019167001. The Release archive and App Store export succeeded,
with preferred signing verified for Debug and Release. Matching archive,
dSYMs, IPA hash, upload log and candidate evidence are retained privately.
Recorded here from #468, which this record supersedes.

Includes all post-build-35 refinements: smaller sign-in layout, spaced camera
actions, reduced helper copy, scoped connection errors, empty selections for
new databases while edits preserve selections, and explicit Analyze access
requests without red Explore row badges.

Apple accepted the upload and completed processing; the PulsHealth internal
group shows **2.5 (36): Testing**. No external beta or App Store review
submission was made. No backend or website deployment was performed.

### 2.5 (35) internal TestFlight (2026-11-16)

Built from clean committed source `341c88064f2ea76bd0ca6f966d3a6312936a7805`
on `codex/collection-requests`. This candidate streamlines connection setup,
groups sync review into expandable samples and aggregates with persistent
actions, moves connection history to Settings, and defaults new exports and
syncs to 30 days. The account button reads “Sign in”.

The signed archive, matching dSYMs, exported IPA hash, upload log and candidate
evidence are retained privately. Focused validation passed 20 package tests
and 12 app tests, with a subsequent full-selection UI check after footer
refinements. The final label/build-number changes compiled in the Release
archive; physical-phone acceptance remains unverified.

Apple accepted the upload and completed processing. App Store Connect showed
**2.5 (35): Testing** in the existing PulsHealth internal group. No external
beta or App Store review submission was made. The backend and public website
were not deployed; hosted request testing retains build 34's backend gates.


### 2.5 (34) internal TestFlight (2026-11-16)

Built from committed source `4adf936` on the Connections / Data requests branch.
The clean signed archive and App Store distribution export preserve the fixed
bundle identifier, HealthKit/background-delivery capabilities and preferred
local signing configuration. Matching dSYMs, the exported IPA hash, upload log
and candidate evidence are retained privately.

Apple accepted the upload and completed processing. App Store Connect showed
**2.5 (34): Testing** in the existing PulsHealth internal group. No external
beta review or App Store review submission was performed, and nothing was
released on the App Store. The hosted backend and public website were not deployed.
Hosted request testing still requires the compatible backend/schema deployment
and synthetic end-to-end checks; physical-phone upgrade, QR, HealthKit and
background-sync acceptance remain unverified for this candidate.

### 2.4 (33) replacement submitted for App Review (2026-10-26)

App Store Connect accepted submission
`31ac9c47-3dc5-4432-a5dc-456f55d2c4bf` on 2026-10-26 at 1:42 PM Pacific.
Both the submission and **2.4 (33)** report **Waiting for Review**.
Automatic release after approval to all users immediately remains selected.
Apple approval and public availability are not yet verified. This replaces
withdrawn build 32; it does not resume that earlier submission.

Explore/Export/Sync changes merged in PR
[#390](https://github.com/PulsHealth/pulshealth/pull/390) as
`9218aa60830f054aac64be8be0396836c313477a`. The build-number change merged in
PR [#391](https://github.com/PulsHealth/pulshealth/pull/391) as
`b1d8e9fe738b595eea5572683ea52a1764430327`. The clean archive source is
`09fd67223d403befcaccb269f9704169a86487d2`; its iOS inputs match that merge.
The archive was built with Xcode 27.1 and the iOS 27.1 SDK. Its IPA, matching
dSYMs, checksums, signing checks, CI references and submission receipt are
retained privately. Distribution verification confirmed the fixed app identity,
iPhone/iPad support, HealthKit/background-delivery entitlements, privacy
manifests, no debugging entitlement and no bundled StoreKit test configuration.

Type pages offer raw readings, aggregates, or both for Export and Sync.
Export selection never starts a run; Sync changes wait for Review and Apply.
Explore uses separate neutral category cards with Workouts easier to find.
Export starts empty, has clearer stable progress and a centered clear-selection
alert, and resets after successful sharing. HealthKit deletion records are
silently excluded from exports; normal sync deletion delivery is unchanged.
The release notes and reviewer walkthrough are updated; existing demo
credentials, screenshots, privacy declarations and release settings are retained.

Candidate CI passed with Xcode 26.5 and 27.0 before submission. The feature had
122 passing local app tests and was installed as a signed development build
for maintainer testing. Physical-device acceptance of the exact distribution
archive remains unverified; no archive-specific acceptance is inferred from
the earlier development install or the submission request.

### 2.4 (32) withdrawn from App Review (2026-10-26)

The maintainer canceled submission
`13ee1efb-7f52-4557-85f7-a1ee13aeca0f` on 2026-10-26 while continuing app
changes and phone testing. App Store Connect was rechecked and reports
**Developer Rejected** for **2.4 (32)**. The submission is no longer awaiting
review; resubmission requires an explicit release decision.

The submission was originally accepted on 2026-10-26 at 10:58 AM Pacific,
with **Waiting for Review** status and automatic release after approval.
Approval, public release, and the live **Made for iPhone Duo** badge were not
verified before withdrawal. The existing 2.3 version remains **Ready for
Distribution**.

PR [#386](https://github.com/PulsHealth/pulshealth/pull/386) merged as
`bba42b51a8d264f99b2868614c8c20949f3a6469` after all required checks passed,
including Xcode 26.5 and 27.0. The clean archive source
`32a04c29d235a22f4b25a420181d4ef293b2d461` is contained in that merge, with
matching app/package inputs. The archive uses Xcode 27.1 and the iOS 27.1 SDK.
The exported IPA, matching dSYMs, checksums, and acceptance receipts are
retained privately. Its distribution signature retains HealthKit and
background-delivery entitlements and disables debugging.

Explore now adapts between a catalog/detail split and compact navigation,
preserving selection across folding. Onboarding clips adjacent pages to its
safe viewport. Explore stats stack at accessibility sizes, category labels
have the full sidebar width, captions wrap, and bounded chart axes remain
legible while surrounding text retains the requested size.

All 109 signed app tests passed on a dedicated Duo simulator with iOS 27.1.
Native checks covered both displays, compact Back/reopening, selection and
export/database draft retention, vertical bars, onboarding clipping, maximum
text-size statistics and chart axes, plus ordinary iPhone/iPad layout smoke
checks. System Health permission completion/share-sheet completion, a connected
pending-Apply bar, and nested sync-detail resizing were not visually exercised.
Physical-device HealthKit/background acceptance for this artifact is unverified.

Four native JPEG screenshots with synthetic data are attached to the version:
outer-display Heart Rate and Export at 1398 × 2034, and inner-display Heart Rate
and charts at 2853 × 2007. They are submitted through the app version, not as
separate Asset Library review items. The existing iPhone/iPad assets and
privacy declarations remain in place. Build 31 was uploaded during preparation
and superseded; it is not selected for this submission.


### 2.3 (30) replacement submitted for App Review (2026-10-22)

Build **2.3 (30)** replaces build 29 in App Review. Apple accepted the
[replacement submission](https://appstoreconnect.apple.com/apps/6757657354/distribution/reviewsubmissions/details/99d44824-58b1-47f1-8400-f67c5a6a4604)
on **2026-10-22 at 15:34 PDT** and reports **Waiting for Review**. Automatic
release after approval to all users immediately remains selected. The earlier
build 29 submission was cancelled to make this replacement; neither this
submission nor its internal TestFlight availability establishes approval or
public release.

The candidate adds collapsed-by-default Explore categories with full category
rows, groups Export layout and ZIP settings under More options, and removes
the requested explanatory blurbs from Explore, Export and Sync. Existing saved
category choices remain respected. All earlier 2.3 changes are retained.
Release notes and build-specific TestFlight guidance were saved; existing
screenshots, review credentials, privacy declarations and prices were retained.

The archive source is `f3e4fd6eca6e47a2ceb8bf3047f8eb652d2c6b23`;
PR [#333](https://github.com/PulsHealth/pulshealth/pull/333) merged as
`77de846c36c2662242124e04454e740f7c10442c` with identical app/package inputs.
[Candidate iOS CI](https://github.com/PulsHealth/pulshealth/actions/runs/39864394363)
passed: iOS 27.0 **584 package and 109 app tests**, no skips; iOS 26.5
**581 package and 101 app tests**, with the documented three/eight platform
skips. Archive and IPA signatures, HealthKit entitlements, privacy manifests,
and matching dSYMs were verified. The exact source, IPA hash, test evidence,
symbols and Apple receipt are retained privately. New physical-device acceptance
for build 30 remains unverified. No backend or website deployment was needed
for these UI-only changes.

### 2.3 (29) submitted for App Review (2026-10-22)

Build **2.3 (29)** was archived from clean source
`7a540f83cd469af051399a80caab82da40e9e105`; the later site-only main revision
`73c839a9014e1d55ea68f5d9c7b8fe3748282bf4` has identical iOS inputs. Apple
processed the build and accepted the
[submission](https://appstoreconnect.apple.com/apps/6757657354/distribution/reviewsubmissions/details/7b66a220-282e-4c1c-920f-0707312b577d)
on **2026-10-22 at 14:58 PDT**. The verified status is **Waiting for Review**,
with automatic release after approval to all users immediately. This is not
Apple approval or a verified public release.

The build includes the aggregate-options crash fix, medication display names
and installation-local UUID aliases, skipping unchanged acknowledged workout
streams, and first-sync selection/history review with the onboarding replay
guard. [Release copy](2.3-copy.md), existing review credentials, screenshots,
pricing and ratings are retained. The signed archive, exported IPA, matching
dSYMs, signature/HealthKit/privacy verification and candidate receipt are kept
privately. The integrated release PR passed iOS CI on Xcode 26.5 and 27.0.
The maintainer reported completed testing before archiving; that general
confirmation is distinct from per-scenario or archive-specific device evidence.

The matching privacy page was published and verified against the tested site
build. Migration 031 and the updated ingest receiver were deployed from
`73c839a9014e1d55ea68f5d9c7b8fe3748282bf4`; its health, revision label,
authentication enforcement and medication-ID column were verified, while the
database container and viewer/API/MCP deployments remained unchanged. No
historical medication repair was performed.

### 2.2 (28) submitted for App Review (2026-10-19)

App Store Connect was checked on 2026-10-22 and reports **Ready for Distribution**
for 2.2 (28). The Waiting for Review status below is historical.

Build **2.2 (28)** was archived from clean source
`644f0eeaf20b87edc6b23996dbd5a5a4821fe6b8`. Apple processed the build, and the
existing internal group reports **Testing**. The signed archive, distribution
IPA, matching dSYMs, privacy/signing verification and candidate evidence are
retained privately. Build 28 replaced build 27 and was submitted with the
subscription group, Monthly, Yearly and Lifetime on 2026-10-19. App Store Connect
reports all **five items Waiting for Review**. Automatic release after approval
is selected; **Apple has not approved this version, and it is not a public
release yet.**

Build 28 adds native Apple subscription management on iPhone/iPad so regular
Apple Account TestFlight subscriptions can be canceled inside the app. The
maintainer confirmed cancellation, Lifetime purchase followed by relaunch and
Restore Purchases, offline Lifetime access, managed-server browser return,
Save & Apply and upload, and CSV/JSON/JSONL exports opened in Files. The
maintainer also explicitly signed off all physical checks. These are
maintainer-confirmed device results, distinct from automated evidence.

All **103 signed iOS 27 app tests passed** locally. The unchanged package retains
the build 27 **567-pass iOS 27** and **564-pass/three-platform-skip iOS 26.5**
evidence. Release-candidate CI passed on both Xcode 26.5 and 27.0. Pricing and
privacy pages retain the previously verified deployment; no backend deployment
was performed for build 28.

On 2026-10-20 the maintainer additionally confirmed that the Explore/Export tap
bug is working and the purchase lifecycle has been tested. These confirmations
supplement the named candidate's acceptance record; they do not establish a new
Apple approval, public release, or device acceptance of subsequent code changes.

### 2.2 (27) internal TestFlight (2026-10-19)

Build **2.2 (27)** was archived from clean source
`37e23d527b1fe889cb4815df684d8ec02e87ac84`, now contained in `release-2.2`
and reconciled into `main`. Apple processed the build and the existing internal
group reports **Testing**. The archive, IPA, symbols, privacy verification,
upload log and candidate evidence are retained privately.

This candidate includes Lifetime Pro, direct purchase choices during the
complimentary gift, and readable scrubbed HTML server-error summaries. Local
checks passed **567 package and 103 app tests on iOS 27.0**, and **564 package
and 95 app tests on iOS 26.5** with the documented three/eight platform skips.
Both iOS CI jobs passed. Pricing/privacy site updates were deployed and checked.
The combined App Review draft contains build 27, the subscription group,
monthly/yearly subscriptions and Lifetime; **it has not been submitted**.

Device testing found that the external subscription-management link cannot
cancel a regular-account TestFlight subscription. Build 28 is being prepared
with Apple's native management sheet. Purchase/restore and the other physical
device acceptance gates remain open; build 27 is not a public release.

### 2.2 (24) internal TestFlight (2026-10-16)

Build **2.2 (24)** was archived from clean `release-2.2` source
`da4a1e0f5a647f8d75707bf39e01c20794c537ce`. Apple accepted and processed build
`fa24eef7-7d24-405b-8c40-2879afc33128`; the existing **PulsHealth** internal
group (two testers) visibly reports **Testing**. What to Test notes are saved.
The signed archive, distribution IPA, matching dSYMs, upload diagnostics and
candidate evidence are retained privately.

This candidate puts Your Own Server first and PulsHealth Managed Server second,
reuses the Settings account session for an explicit managed-server connection,
and explains capacity and the signup waitlist only when creating an account.
The Sync introduction and hosting/Pro comparison copy were shortened.

Signed simulator app checks passed: **89 tests on iOS 27.0**, no skips, and
**85 on iOS 26.5**, with the four documented StoreKit platform skips.
The unchanged package tree retains its verified 557-test iOS 27.0 and
554-pass/three-skip iOS 26.5 evidence. The archive and distribution export have
valid signatures, matching symbols, the expected privacy manifests and no
local StoreKit configuration.

**No app or subscription was submitted for App Review, and no backend or site
was deployed.** The companion viewer's `/api/native/connect` endpoint must be
deployed before the new managed-server connection can work; this prerequisite
is included in the beta notes. Physical-device and real sandbox purchase/restore
acceptance remain unverified for this build.


### 2.2 (23) internal TestFlight (2026-10-15)

Build **2.2 (23)** was archived from clean source
`527a2373065b377ed73c7decf9d8105eb67d642c`, whose tree was merged through
[PR #263](https://github.com/PulsHealth/pulshealth/pull/263). Both iOS SDK
checks passed. Apple accepted and processed build
`58290525-2c53-46ae-8611-04818f02f367`; the existing **PulsHealth** internal
group (two testers) visibly reports **Testing**. The build's What to Test notes
cover Free/Pro limits, purchase, restore, cancellation, expiration, offline
access and background/backfill behavior. The signed archive, matching symbols,
source receipt and upload diagnostics are retained privately.

The **PulsHealth Pro** group and monthly/annual products are configured with
US prices of **$1.99/month** and **$9.99/year upfront**, Apple-calculated
localized prices, availability in all 175 current territories, English display
metadata, review notes and an actual app paywall screenshot. Both products are
at service level 1 and inherit the app's tax category. Paid Apps Agreement,
USD banking, U.S. W-9 and compliance statuses were verified **Active**.

This is an internal beta upload. **No app or subscription was submitted for
App Review, and physical-device purchase/restore acceptance is unverified.**
No backend or website deployment was performed. See
[subscription acceptance](subscriptions.md#release-acceptance).


### 2.1 (22) submission (2026-10-12)

Build **2.1 (22)** was archived from clean source
`0075669f9747efde025a4079a295b9a04f712116`, with iOS inputs identical to
`b5c396f`. The [iOS 26.5 and 27 CI run](https://github.com/PulsHealth/pulshealth/actions/runs/38324962495)
passed for those inputs. The signed archive and matching arm64 dSYM UUID
`C6EC4D64-C749-37EE-A04E-CF4D4AA4C8A0` were verified. The local App Store IPA
exported from that archive has SHA-256
`2948eca3349694669625238d94772c77ff8cef57c3ed75c2b4212929ebf80af1`; the archive, dSYMs, upload log and candidate evidence
are retained privately. Apple processed uploaded build
`ba3fb9b3-cd3c-4731-8829-1929c0b1188a` successfully.

[Submission](https://appstoreconnect.apple.com/apps/6757657354/distribution/reviewsubmissions/details/49dfb242-1ebb-49e1-8769-85e16e35d525)
`49dfb242-1ebb-49e1-8769-85e16e35d525` was submitted on **2026-10-13 at
01:04 UTC** (October 12, 18:04 PDT) and visibly reports **Waiting for Review**.
Automatic release after approval, to all users immediately, is selected.
App Store Connect was rechecked on **2026-10-15** and reports **Ready for
Distribution** for 2.1 (22); the Waiting for Review status above is historical.
Existing ratings are preserved.

The submission includes the approved subtitle, promotional text, description,
94-character keywords and version-specific release notes from `listing.md`.
Style A has no top wordmark and its export illustration reads JSON. Five fresh
synthetic iPhone cards (1320 × 2868) and five iPad cards (2064 × 2752) were
visually inspected, dimension-checked and uploaded in campaign order. Their
JPEG hashes and source captures are retained with the private candidate.
App Privacy is unchanged; the archive still declares eleven collected types
and no tracking. The existing review account signed in successfully through
the hosted viewer and was signed out after verification. Review notes describe
the new saved-database and export options.

The maintainer explicitly authorized submission and automatic release.
**Physical-device/TestFlight installation acceptance for build 22 is
unverified**; CI and synthetic simulator captures are not device acceptance.
No backend or marketing-site deployment was performed as part of this
App Store submission.


### Final 2.0 candidate (2026-10-10)

The maintainer confirms device and email acceptance and authorizes release.
The histogram fix and Activity diagnostics changes required a replacement upload;
2.0 (21) uploaded successfully on 2026-10-10. Its signature, matching dSYMs,
bundled knowledge, archived manifests and eleven-category Xcode privacy report
are verified. Apple processed build 21 successfully; it is selected in the
2.0 submission with automatic release after approval. Apple accepted submission
`57eba397-20e0-4cdb-826a-acaf82187960` on 2026-10-10 at 23:24 UTC;
status is **Waiting for Review**. This is submitted software, not yet shipped.

PR [#185](https://github.com/PulsHealth/pulshealth/pull/185) merged the candidate
as `237b22d6ca17339b84c0d22f32bc4b56b76e1e1a` after all 13 CI checks passed,
including Xcode 26.5 and 27.0. The merged app/package inputs match the archive.
See [candidate reconciliation](../release-readiness-2026-10-08.md#final-candidate-reconciliation--2026-10-10).

### Historical 2.0 preparation evidence (2026-10-08)

- Build **2.0 (20)** processed successfully and was selected in the 2.0 draft,
  and was **Testing** in the existing internal TestFlight group at that check.
  Device acceptance was subsequently confirmed on 2026-10-10. No App Store
  review submission was made during the initial preparation.
- Seven refreshed screenshots were uploaded for each device family: iPhone
  Dynamic Island large display (1320 × 2868) and iPad 13-inch (2064 × 2752).
  The required medium iPhone slot inherits the large assets. Both sets replace
  the inherited 1.6 images and use synthetic simulator fixtures only.
- The current age questionnaire is completed: medical/treatment information
  **Infrequent**, health/wellness topics **Yes**, alcohol/drug references
  **Infrequent**. Apple calculates **13+**, with regional exceptions, and
  **12+** on operating systems earlier than version 26. No age override.
  Only app-visible content was counted: brief category descriptions include
  healthcare confirmation and intervention guidance; alcohol types describe
  drinking/intoxication, and hearing types describe safe-listening thresholds.
  Full website knowledge-base articles are not shown by the app and were not
  counted. See Apple's [rating definitions](https://developer.apple.com/help/app-store-connect/reference/app-information/age-ratings-values-and-definitions/).
- An external beta group and the requested tester were prepared. A later
  setup session submitted build 20 for Beta App Review; its last recorded
  status was Waiting for Review. This is separate from App Store review.
  Recheck Apple for current beta access; tester identities and credentials
  stay out of this repository.


What is actually on the store, so the next submission starts from a record
rather than from memory. Add a row per release; builds that went to TestFlight
only are noted under the release that superseded them.

| | |
|---|---|
| Listing | [apps.apple.com/us/app/pulshealth/id6757657354](https://apps.apple.com/us/app/pulshealth/id6757657354) |
| Bundle ID | `com.pulsHealth.PulsHealth` |
| Category / rating / price | Health & Fitness (secondary: Utilities) · 4+ · Free |
| First released | 2026-01-21 |
| App Privacy | "Data Linked to You" since 2026-10-02. Published update verified 2026-10-08: eleven types (Name, Email Address, Health, Fitness, User ID, Device ID, Precise Location, Sensitive Info, Other User Content, Product Interaction, Other Diagnostic Data), all App Functionality, linked, not tracking; changed without submitting a new binary. "Data Not Collected" before 2026-10-02. |

| Version | Released | Notes |
|---|---|---|
| 1.6 (19) | 2026-10-01 | Current version on the store. Explore, Export, Sync and Settings tabs; Explore analyses of a type's past year, with summaries kept on the device; an Export builder that needs no database (CSV or JSONL, optionally zipped); iOS 27 limited Health history handled without overwriting what the app cannot read; a four-page first run whose Health page cannot be skipped, calling the sync destination "your database". Also carries 1.5's pairing from a link, the Camera app or the clipboard, and recent-data-first background sync. Built with Xcode 27.0 (iOS 27.0 SDK). Submitted 2026-09-30, approved and released automatically 2026-10-01. Screenshots from the simulator with the demo fixtures (`listing.md` § Screenshots). The review instance received no uploads. 1.5 (16) and 1.6 (17, 18) went to TestFlight only. |
| 1.4 (15) | 2026-09-19 | Self-hosted sync: first-run onboarding with QR pairing, Keychain token, per-server sync state, capabilities-gated UI, published type vocabulary. Build 14 was rejected under 5.2.5 ("Apple" in the subtitle) and 5.1.1(iv) (a skippable pre-permission screen); build 15 fixed both. Reviewed on an iPad Air 11-inch (M3). |
| 1.3 | 2026-01-24 | CSV/JSON export app with QR data requests. |

### Historical deployed candidate evidence — 2026-10-08

Release fixes merged in PR #173 as `d8dcfbd` after all 13 CI checks passed,
including Xcode 26.5 and 27.0. Production ran that revision at the initial deployment; migrations 026–028,
strict seven-day backup retention and the independent deletion ledger are
verified. Disposable live account tests covered login, pairing, tenant isolation,
reporting dates, ingestion and completed deletion with revoked access.

The App Store draft holds the approved review account and final 3,488-character
notes; the existing contact details remain unchanged. A separate beta review
account prevents beta deletion testing from invalidating App Store access.
Xcode’s generated aggregate privacy report confirms all eleven declared types.
No Apple-server privacy-report claim is inferred from that local report.

Physical-device and signup/recovery email acceptance were pending at that
deployment; the maintainer confirmed them on 2026-10-10. External beta setup
subsequently submitted build 20 for Beta App Review. Current final-candidate
status is recorded above.
