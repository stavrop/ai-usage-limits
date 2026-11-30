# Changelog

All notable changes to AI Usage Limits are documented here.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.3] - unreleased

### Added
- **GitHub Copilot.** Connect with a short code on GitHub's own sign-in page
  (the OAuth device flow, using the public Copilot editor plugin client). Shows the
  monthly quotas your plan meters — premium requests on paid plans, chat and
  completions on Copilot Free — with used/total counts, overage and the reset
  date, in the dashboard and both widgets. Usage comes from
  `api.github.com/copilot_internal/user`. A GitHub account without Copilot is
  refused at connect rather than shown as an empty card.
- The demo includes a sample Copilot card.

## [1.2] - 2026-10-01

### Changed
- The privacy policy and terms now live on https://www.georgiosstavropoulos.com (`/privacy#ai-usage-limits`, `/terms#ai-usage-limits`); the old `docs/privacy.html` and `docs/terms.html` redirect there. `docs/build.py` regenerates those pages from `PRIVACY.md` and `TERMS.md`, so re-apply the redirect if you run it.

### Added
- **Tip jar.** Three one-off in-app purchases (Buy me a coffee / a pizza /
  a book), reachable
  from About › Support this app › Leave a tip and from the occasional support
  prompt. They are consumables that unlock nothing: there is no paid tier, no
  entitlement to check and nothing to restore, and the screen says so.
  - The only thing recorded is a local flag saying a tip was left, so the support
    prompt stops asking. **Settings → Delete all data** clears it.
  - `AIUsageLimits.storekit` drives the simulator, so the flow can be exercised
    without a sandbox account. It is a Debug-only scheme setting and never reaches
    a release build.

### Fixed
- **Claude pay-as-you-go credits were 100× too large** — "US$0.00 of US$6,000.00"
  for a $60.00 cap. Both credit blocks report money in minor units scaled by an
  exponent (`decimal_places`, or `exponent` on the newer `spend` block), which
  the macOS app has always honoured and iOS read as whole currency units. The
  newer `spend` block is now parsed too, and preferred when present.
- **A reset more than a week out showed only a weekday** — "resets in 25d 3h ·
  Sat 13:29" reads as *this* Saturday when the real reset is late next month.
  Past a week the calendar date is spelled out. The whole line is now built from
  localized date templates instead of a literal `h:mm a`, so a 24-hour region
  gets 13:29 and a 12-hour one 1:29 PM.
- **ChatGPT reset times never appeared**, though the macOS app shows them. Two
  causes, both needed: `reset_at` arrives as a Unix epoch *number* and the shared
  date parser accepted only ISO-8601 strings, and the relative fallback was read
  from `resets_in_seconds` where the payload carries `reset_after_seconds`.

- **Cursor never showed usage.** The session cookie must be `<user id>%3A%3A<token>`
  (a bare token gets 401) and the percentages sit under `individualUsage.plan`.
- **Grok sign-in was refused** with "redirect_uri does not match any registered
  URI": xAI allowlists exactly `http://127.0.0.1:56121/callback`, not any
  loopback port. A free Grok account now reads "No limits reported" instead of
  a "$0 of $0" credits line. xAI's token endpoint also requires form-encoded
  bodies (JSON gets HTTP 415).

### Changed
- Terms §6 and the privacy policy describe the tip jar; the README's support
  section leads with it rather than with the external link.

### Notes
- This replaces the external "Buy me a coffee" link removed in 1.0.1 (build 6)
  under App Review guideline 3.1.1. A donation path other than In-App Purchase is
  permitted on only a handful of storefronts, and the app ships to 174.

## [1.0.1] - 2026-08-30

### Added
- **Sample data mode.** Every provider here is an account with another service,
  so there was no way to see what the app does without signing in to one first.
  A new demo fills the dashboard and both widgets with fixed, made-up figures —
  offered on the last onboarding page, from the empty dashboard, and as a toggle
  in Settings.
  - Nothing is fetched, nothing is written to the Keychain and nothing is written
    to the shared usage cache: the readings exist only in memory, so switching
    the demo off shows the real data exactly as it was left.
  - Labelled as sample data wherever it appears — a banner above the cards, a
    "Sample" marker in the widget footer, and a fictional account label.
  - Connecting a real provider turns it off automatically.
- Settings rows now track *stored credentials* rather than what is on screen, so
  the demo can never make a provider look signed in when it isn't.

### Fixed
- A provider whose session died mid-use kept its "Connected" checkmark in
  Settings until the next refresh, because only the displayed list was pruned.
- The sample account label could appear against a genuinely connected provider
  when the demo was switched on from Settings.
- Lock Screen and inline widgets showed sample figures with no marker at all —
  the "Sample" label lived only in the footer, which those families don't draw.
- Sample reset times are now anchored to each window's own cycle rather than to
  "now", so a countdown ticks down and rolls over instead of snapping back to
  the same value on every refresh.

## [1.0] - 2026-08-25

### Added
- Initial public release of the iOS app.
- **iPhone only.** The layout targets one-handed phone use and has never been
  tested on iPad, so claiming iPad support would ship an unverified surface.
- **Five providers**: Claude and ChatGPT (loopback OAuth), Grok (loopback OAuth),
  Cursor (browser approve + poll) and OpenRouter (API key). Only Claude and
  ChatGPT have been verified end to end; Grok and Cursor are implemented from
  public sources and remain untested.
- **Onboarding** that explains what the app does and how credentials are handled
  before asking for anything, and supports finishing with nothing connected.
- **Settings**: connect / reconnect / disconnect each provider, refresh cadence,
  alert threshold, and **Delete all data** — which clears every credential, cached
  reading and preference, then resets onboarding.
- **About**: version, support and feedback links, and a **Privacy & connections**
  screen listing the exact scopes each provider is asked for, read from the code
  so it cannot drift.
- **Two widgets**: *All Providers* (one bar each) and *Single Provider* (one
  provider in full detail), both with an "Updated HH:MM" footer that marks stale
  cached values.

### Security
- Claude sign-in requests **read-only scope**: `org:create_api_key user:profile`.
  The server does not grant the first, so the issued token carries `user:profile`
  alone and cannot send prompts or spend the user's allowance.
- Credentials are stored per provider in the Keychain, so one provider breaking or
  being disconnected never disturbs another.
- The OAuth loopback listener binds **127.0.0.1 only** and exists for the duration
  of a single sign-in.
