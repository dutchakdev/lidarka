# TestFlight public beta

Lidarka 1.0 gets a public beta before the App Store release: anyone with the public link joins through TestFlight, installs the App Store candidate build, and sends feedback from the app (a screenshot) or by email. App Store Review Guideline 2.2 does not allow demos, betas or trial versions on the App Store itself ("use TestFlight instead"), so the public beta is TestFlight's external testing and never a separate App Store listing.

**Single source of truth — `config/app-store/testflight.json`** and the text files beside it in `config/app-store/testflight/`: Test Information per locale (`en-US`, `uk`: beta description, feedback email, marketing and privacy policy URLs), "What to Test" per locale (used for each submitted build), the Beta App Review notes (English) and the external group. Copy lives only there; this document explains the flow. The `beta` task syncs it into App Store Connect (ASC), the same way the [`listing`](app-store.md#syncing-with-asc-the-listing-task) task syncs the App Store listing.

```mermaid
flowchart LR
  F["config/app-store/testflight.json<br/>+ testflight/*.txt"] --> P["run beta plan<br/>diff only (GET requests)"]
  P --> A["run beta apply<br/>Test Information, Beta App Review info,<br/>group 'Public beta'"]
  B["run testflight --appstore<br/>App Store candidate, tag build/N<br/>'App Store X.Y.Z (N)'"] --> D
  A --> D["run beta submit N --dry-run<br/>checks, what would change"]
  D -->|owner's OK| S["run beta submit N<br/>What to Test, build into the group,<br/>Beta App Review submission"]
  S --> R["Beta App Review<br/>(Apple)"]
  R -->|approved| L["public link<br/>testers join"]
```

## Commands

```sh
node scripts/ci/asc-beta.cjs check                                       # Linux: limits and forbidden words, offline
node scripts/ci/asc-beta.cjs candidate <N>                               # Linux: is build N an App Store candidate? offline
bash scripts/remote-xcode/remote-xcode.sh run beta plan                  # what would change in ASC; writes nothing
bash scripts/remote-xcode/remote-xcode.sh run beta apply                 # sync to ASC; a second run changes nothing
bash scripts/remote-xcode/remote-xcode.sh run beta submit <N> --dry-run  # every submit check, read only
bash scripts/remote-xcode/remote-xcode.sh run beta submit <N>            # owner's OK only: submit build N for Beta App Review
node --test scripts/ci/asc-beta.test.cjs                                 # the same rules + plan/apply/submit against a fake ASC
```

`<N>` is the build number (12 digits) from the tag `build/<N>`: `git tag -n1 -l 'build/*'`.

- **Where:** on the build Mac, because the ASC API key lives only there; `scripts/ci/beta.sh` loads and masks it as `listing.sh` does. The script is `scripts/ci/asc-beta.cjs`; it reuses `asc-listing.cjs`'s client (`Connect`: `plan` refuses any non-GET request itself; retries 429/5xx/network errors up to 6 times, POST only on 429). The Mac knows the `beta-*` jobs only after its Mac-side scripts are reinstalled ([remote builds](../dev/remote-builds.md#initial-mac-setup)); an older install refuses them with exit 2 and runs nothing.
- **`check`** also refuses copy written for the wrong release scope: `variant` in `testflight.json` must match the code (`ReleaseScope.current.aiProcessing`, as for the listing). The beta texts are written for `ai`. If 1.0 ships without AI, rewrite them and set `variant` to `noai`. Besides the listing's forbidden words, the beta never says ±/mm accuracy, Room mode or Mac.

## What `plan` / `apply` set

| ASC (TestFlight) | From | Notes |
|---|---|---|
| Test Information, `en-US` and `uk` | `locales.<l>`: `description`, `feedbackEmail`, `marketingUrl`, `privacyPolicyUrl` | created when missing; `uk` uses the `/uk/` website pages |
| Beta App Review Information: notes, sign-in required | `review.notes` (`testflight/review-notes.txt`), `review.demoAccountRequired` (false) | how to test without LiDAR, no sign-in, the purchase in the sandbox |
| Beta App Review Information: contact | **copied** from the editable App Store version's App Review Information | name, phone and email are never stored in the repository; output masks them (`R… D…, phone +380…047, email …@aws.ci`). If no editable version has a complete contact, it is reported as `owner:` and nothing is written |
| External group "Public beta" | `group` | created when missing (feedback on), then public link on, limit on, limit 10 000. If ASC refuses the public link for now (HTTP 409/422, possibly until a first build is approved), that is an `owner:` line, not a failure: `apply` or `submit` sets it later |

Never touched: builds, the internal group "main", individual testers, the beta license agreement (empty, optional), and nothing is ever deleted or submitted. `plan` ends with `asc-beta: OK: plan: N change(s) to make`; right after `apply` it must say `0 change(s)`.

## Submitting a build: `submit <N>`

A separate, explicit step, run **only with the owner's OK**: once Beta App Review approves the build, the public link serves it to anyone who has it. The order:

1. **App Store candidate, checked on the dev host before any Mac.** Only a build made by `run testflight --appstore` (no internal tools: [App Store build](../dev/releasing.md#app-store-build)) goes to the public beta. ASC cannot tell the difference; the repository can. `asc-beta.cjs candidate <N>` accepts the tag `build/<N>` with the message `App Store <version> (<N>)` (the dispatcher writes it for `appstore` jobs), or a dispatcher log `build/remote/*-appstore.log` (this checkout's or the main worktree's) that contains `testflight: OK: build <N>` (for builds tagged before this distinction existed). A tag that says `TestFlight …` is a build with the internal tools and is refused even with `--yes-this-is-an-appstore-build`. When there is no tag and no log at all, that flag is required; use it only for a build you know came from `--appstore`. The build Mac's clone has no tags or logs, so the dispatcher passes the flag to the Mac once it has checked.
2. **Read-only checks, then changes:** Test Information and the Beta App Review notes match the repository and the contact is complete (otherwise: run `beta apply` first); the group exists; build `<N>` exists, is `VALID` and not expired; its external state is `READY_FOR_BETA_SUBMISSION`. A build already submitted, in review, approved, rejected or with a submission on record is refused. Any refusal changes nothing.
3. **Changes:** the build's "What to Test" for `en-US` and `uk` (`locales.<l>.whatsNew`), the build added to "Public beta", the Beta App Review submission. At the end it prints `public link: https://testflight.apple.com/join/…`.

`--dry-run` runs the same checks and prints each change as `~ would …`, writing nothing. Without it, it ends with `asc-beta: OK: submit, build N: … submitted for Beta App Review`.

## Owner

- Approve each `run beta submit <N>`; review the `--dry-run` output first.
- Keep the App Review contact current in the App Store version's App Review Information; `beta apply` copies it.
- After approval: share the public link (website, posts); the group is capped at 10 000 testers.
- Watch feedback in ASC › TestFlight › Feedback and at `lidarka@aws.ci`.
- In TestFlight the support-tier purchases run in Apple's sandbox and charge nothing; the texts say so. Testers' sandbox purchases do not carry over to the App Store.
- TestFlight builds expire after 90 days; submit a newer candidate before that.

## State

2026-12-11: `beta apply` set the test information (en-US, uk), the Beta App Review information (notes, no sign-in, the contact from the App Store version) and the external group "Public beta" with its public link on (limit 10 000): **https://testflight.apple.com/join/kSC23vV6**. On 2026-12-11 `beta submit 202612112120` put build 1.0.0 (202612112120) in the group and submitted it: Beta App Review `WAITING_FOR_REVIEW`. The link serves it once approved.

