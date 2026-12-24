# Fibo | Google verification and public TestFlight roadmap

**Release goal** — An external tester installs Fibo from a public TestFlight link, uses local features without an account, then connects a personal Gmail or Drive account through Google's account chooser. The tester can grant one integration, decline the other, and disconnect later. They need neither an invitation to the Google project nor their own OAuth credentials.

**Recommended route** — Keep the two read-only integrations. Start the website, privacy audit, and Apple beta preparation in parallel. Open the full public beta after Google approves the requested scopes and Apple clears the external build. For an earlier local-only beta, ship a separate build with Google connection and automatic Drive lookup disabled, including for upgraded installations. Describe that limitation in What to Test.

## Release baseline · December 22, 2026

| Area | Finding | Release implication |
| --- | --- | --- |
| Google audience | The current setup is reported as External / Testing. Confirm the project and audience in Google Auth Platform. | Testing permits up to 100 listed test users. For Fibo's scopes, grants normally expire after seven days. Publishing alone can still leave warnings and a lifetime unverified-user cap. [Google audience rules](https://support.google.com/cloud/answer/15549945?hl=en) |
| Website | [Homepage](https://senthil-sekar.github.io/fibo-ai/), [privacy policy](https://senthil-sekar.github.io/fibo-ai/privacy-policy/), [support](https://senthil-sekar.github.io/fibo-ai/support/) and [terms](https://senthil-sekar.github.io/fibo-ai/terms/) are live. | Search Console confirmed site ownership. Edit the [gh-pages branch](https://github.com/senthil-sekar/fibo-ai/tree/gh-pages) to update the public site. |
| TestFlight | App Store Connect reports build 1.0 (5) in internal testing and ready for external beta submission. The English beta marketing and privacy URLs were saved and verified. | Prepare the external group and review materials. Build a new candidate containing the production configuration and newer fixes. |
| Google review | The repository shows the permissions requested by the app. Google Console approval status, verified domains and production project ownership still need confirmation. | Record the production project ID, owner, reviewer contact and status in a private release record. Keep credentials out of this document. |

## Deliverables

### 1. Public Fibo website and verified domain

- [x] **Owner** — Publish the Fibo site at `https://senthil-sekar.github.io/fibo-ai/` with a dedicated GitHub Pages branch.
- [x] **Website** — Show Fibo's identity, product examples, optional Google permissions, disconnect instructions and links to privacy, support and terms. Verified the live pages at 320, 390 and 1440 pixels.
- [x] **Owner** — Search Console confirmed ownership of `https://senthil-sekar.github.io/` using the [HTML verification file](https://senthil-sekar.github.io/google4a800695803255b1.html). Keep it deployed in the root portfolio site's Astro `public/` directory.
- [ ] **Owner** — Confirm the verifying account is an owner or editor of the production Google Cloud project. Add `senthil-sekar.github.io` under Authorized domains in Google Auth Platform and confirm Google accepts it. Use the same canonical links in Google branding, Fibo, and App Store Connect.

**Complete when** a signed-out visitor can reach every page from the homepage, the links return the intended content, and Google recognizes the domain ownership. [Google website and branding requirements](https://developers.google.com/identity/protocols/oauth2/production-readiness/restricted-scope-verification)

### 2. Production Google identity and minimum permissions

- [ ] **Owner** — Retain the existing test project for development. Create or confirm a separate production project, enable Gmail API and Drive API, configure External audience, and set monitored support and developer contacts. [Google OAuth policies](https://developers.google.com/identity/protocols/oauth2/policies)
- [ ] **iOS** — Register the production iOS client for `com.fibo.personalai`. Wire the release configuration into [Config.xcconfig](../Config.xcconfig), [Info.plist](../Fibo/Info.plist) and [Configuration.swift](../Fibo/Utilities/Configuration.swift). Verify the archived app's client ID and callback schemes. Test upgrading from the old client, including a clear reconnect path when an old token cannot refresh.
- [ ] **Owner** — In [Branding](https://console.cloud.google.com/auth/branding), submit the app identity, domain and links for review. Publish approved branding before requesting data-access verification. Use [Data Access](https://console.cloud.google.com/auth/scopes) to declare exactly the scopes the release requests. Follow the production publishing prompts and track each review separately.
- [ ] **iOS** — Ask for each integration only when the user chooses it. Confirm that Gmail alone works, Drive alone works, and denying either leaves local chat available.

| Permission | Draft justification for Google | Evidence to show |
| --- | --- | --- |
| `openid`, `userinfo.email` | Identify the Gmail account the user selected so they can distinguish and manage connected accounts. | Account label and disconnect controls. Confirm both scopes are used. |
| `gmail.readonly` · restricted | Fibo searches the user's inbox on request and summarizes relevant message bodies on the device. Headers alone omit payment details, deadlines and requests that appear only in the body. | Ask “Check my inbox” using sample messages. Trace an amount and deadline to a source. Show read-only behavior. |
| `drive.readonly` · restricted | Fibo finds existing files by topic and reads matching content to answer a question even when the user does not know the filename. A per-file grant cannot discover arbitrary existing documents across Drive. | Ask about a fact in a sample PDF that was never picked or imported. Show the cited file and how to disable access. |

If the product changes to user-selected files only, reassess [Drive's narrower drive.file scope](https://developers.google.com/workspace/drive/api/guides/api-specific-auth). Gmail message summaries would still require [Gmail restricted-scope review](https://developers.google.com/workspace/gmail/api/auth/scopes).

### 3. Privacy, security and evidence of on-device processing

- [ ] **iOS** — Review [Gmail](../Fibo/Services/EmailService.swift) and [Drive](../Fibo/Services/DriveService.swift) authorization together. Both use PKCE. Gmail sends a state value but its callback currently extracts only the code. Drive's flow lacks an explicit state check. Bind each callback to its originating request, validate the expected redirect and state, and test cancellation, mismatches, replay and concurrent attempts.
- [ ] **iOS** — Test token refresh, expiry, Keychain failure, local disconnect and revocation through Google. Confirm that disconnecting stops further reads, clears the intended credentials and explains what happens to previous replies. Check both services connected to the same account.
- [ ] **Privacy** — Document the path from a user request through Google APIs, temporary excerpts, on-device inference and saved output. Include automatic Drive fallback on unmatched personal lookups, the conditions that trigger it, and the Strict Local control. Make the behavior clear before connection. Verify that Strict Local blocks Google requests even with existing credentials.
- [ ] **Privacy** — Audit [chat history and source metadata](../Fibo/Views/Chat/ChatView.swift), [legacy email and encrypted backup records](../Fibo/Assistant/BackupService.swift), local indexes, caches, diagnostics, exported files and deletion. Record what persists, where, for how long and how the user can remove it. Test deletion and restore on both clean installs and upgrades.
- [ ] **QA** — Put unique synthetic phrases into an email and a Drive file. Exercise direct questions, implicit Drive lookup, follow-ups, suggested actions, retries, web search, app restart and diagnostics export. Capture redacted network destinations and payload checks. Verify that Google-derived text, source titles and tokens stay out of unrelated services, including search providers. Document user-initiated exports separately.
- [ ] **Privacy** — Update the [public policy](privacy-policy.md) and [in-app policy](../Fibo/Views/Profile/PrivacySupportViews.swift) together. Explain access, use, storage, sharing, deletion, revocation and AI use. Include an explicit Google API Services User Data Policy and Limited Use commitment. Confirm that Google data is never used to train a shared model. [Workspace user data policy](https://developers.google.com/workspace/workspace-api-user-data-developer-policy)

**Complete when** the release build matches the disclosures and the review packet includes a data-flow diagram, redacted network evidence and a retention/deletion test record. Ask Google to confirm whether an independent security assessment applies. If the app can access restricted data through a third-party server, plan for Google's annual assessment process. Track any required assessor, cost, remediation, approval letter and renewal date. [Google assessment criteria](https://developers.google.com/identity/protocols/oauth2/production-readiness/restricted-scope-verification)

### 4. Google verification submission

- [ ] **Product** — Prepare a clean test account with fictional emails and PDFs. Record an unlisted YouTube demo of the production client's complete authorization flow. Show Fibo's identity, the consent screen, each grant and the feature using it. Demonstrate Gmail summaries, Drive discovery, saved answers, disconnect and deletion. Keep credentials and personal data out of the recording.
- [ ] **Owner** — Submit the scope justifications, video, reviewer access instructions, and data handling evidence through the [Verification Center](https://console.cloud.google.com/auth/verification). Describe Gmail as email productivity and Drive as user-facing document search. Explain the on-device inference path and the role of optional web search.
- [ ] **Owner** — Monitor the review contact, respond to requests, and record the approved project, scopes and any assessment decision. Replace test-user enrollment instructions in the app and on the website once public access works.

**Complete when** branding is published, both restricted scopes are approved, any required assessment is accepted, and a fresh consumer account outside the tester list can connect without an unverified-app warning. Also test a managed Workspace account and provide guidance for administrator restrictions.

### 5. External TestFlight distribution

- [ ] **Release** — In [Fibo on App Store Connect](https://appstoreconnect.apple.com/apps/6848851392/testflight/ios), confirm an internal group exists, create an external group, fill the beta privacy and marketing URLs, verify support and review contacts, and prepare What to Test. Include instructions for downloading a small model and testing without a Google account.
- [ ] **Release** — Upload an external-eligible candidate using the next available build number. Verify signing, extension version, processing, encryption declarations and the production OAuth configuration. Add the build to the external group and submit for TestFlight App Review. Supply working reviewer access for the features offered.
- [ ] **QA** — On a physical iPhone, install via an external invitation. Check fresh install, upgrade, Gmail-only, Drive-only, both connected, denied permission, revoked permission, offline use, Strict Local, disconnect and deletion of saved data. Verify a session still works beyond the old seven-day testing window.
- [ ] **Release** — After Apple approval, enable the public link for a small initial cohort, for example 25 testers. Expand after reviewing sign-in failures, incorrect source use, crashes and privacy feedback. Apple supports up to 10,000 external testers per app. [Apple external testing guide](https://developer.apple.com/help/app-store-connect/test-a-beta-version/invite-external-testers)

**Full public beta exit criteria** — A tester outside both development teams can join through the public link, use Fibo locally, authorize Gmail and Drive independently, get a grounded answer from each, and disconnect. Save dated evidence of Google approval, Apple approval and the successful external install.
