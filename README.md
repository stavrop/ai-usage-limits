# AI Usage Limits

[![License](https://img.shields.io/badge/license-Apache--2.0-blue.svg)](LICENSE)
[![Platform](https://img.shields.io/badge/platform-iOS%2017%2B-lightgrey.svg)](#build)
[![Buy me a coffee](https://img.shields.io/badge/%E2%98%95-buy%20me%20a%20coffee-ffdd00.svg)](https://buymeacoffee.com/stavrop)

See how much of your **Claude**, **ChatGPT**, **GitHub Copilot**, **Grok**,
**Cursor** and **OpenRouter** allowance you've used — and when each one resets — without opening
a single dashboard. iPhone app with configurable Home Screen and Lock Screen
widgets.

> **Unofficial — not affiliated with Anthropic, OpenAI, GitHub, xAI, Anysphere or
> OpenRouter.** It reads **undocumented** usage endpoints and reuses the public
> OAuth clients that each provider's own CLI uses, so it may break at any time and
> could conflict with a provider's terms of service. Use it **at your own risk**.
> It authenticates only with *your own* logins and sends each token only to its own
> provider; nothing goes anywhere else.

## Why it exists

Every provider shows your remaining quota somewhere, and it's somewhere different
every time. This puts them on one screen and one widget.

There's also a macOS sibling — [**AI Usage
Monitor**](https://github.com/stavrop/ai-usage-monitor), a menu bar app for Claude,
ChatGPT and Copilot. It works differently: it reads credentials your desktop CLIs already
wrote, while this app signs in itself, because a phone has no `~/.claude` to read.

## Privacy

**No server, no analytics, no account.** Credentials live in your device Keychain,
usage figures are cached on-device for the widget, and each token is sent only to
the provider it belongs to. **Settings → Delete all data** erases all of it.

See the [privacy policy](https://stavrop.github.io/ai-usage-limits/privacy.html)
([source](PRIVACY.md)) and [terms](https://stavrop.github.io/ai-usage-limits/terms.html),
and **About → Privacy & connections** in the app for the exact scopes each
provider is asked for.

## Providers

| Provider | Sign-in | Usage source | Confidence |
|---|---|---|---|
| **Claude** | Loopback OAuth (PKCE) | `api.anthropic.com/api/oauth/usage` | Verified |
| **ChatGPT** | Loopback OAuth (PKCE), port 1455 | `chatgpt.com/backend-api/wham/usage` | Verified |
| **Copilot** | GitHub device code | `api.github.com/copilot_internal/user` | Verified |
| **Grok** | Loopback OAuth (PKCE) | `cli-chat-proxy.grok.com/v1/billing` | Untested |
| **Cursor** | Browser approve + poll | `cursor.com/api/usage-summary` | Untested |
| **OpenRouter** | API key | `openrouter.ai/api/v1/key` | Officially documented |

Copilot shows the monthly quotas your plan meters: premium requests on paid plans,
chat and completions on Copilot Free. Quotas a plan leaves unlimited are not
shown.

Only OpenRouter has a supported, documented API. The rest are reverse-engineered
from each provider's own CLI, and Cursor most speculatively of all. Issues and
fixes welcome — see [CONTRIBUTING.md](CONTRIBUTING.md).

Deliberately **not** included: Gemini, Mistral, DeepSeek and similar expose
per-key billing dashboards rather than subscription limits with reset windows, so
they'd render as an empty or misleading card. Antigravity is excluded because its
Google flow requires the broad `cloud-platform` scope — too much authority to ask
for in exchange for a usage percentage.

## How sign-in works

Two constraints shape it:

1. **Providers block sign-in inside embedded web views** (Claude's consent page is
   Arkose-gated and fingerprints the runtime). `ASWebAuthenticationSession` runs
   out of process in real Safari, which passes — and means the app never sees your
   password.
2. **The OAuth redirect is `http://localhost:<port>/…`**, and
   `ASWebAuthenticationSession` only auto-detects custom-scheme or universal-link
   callbacks — neither registrable against a public client id we don't own. So
   [`Shared/LoopbackServer.swift`](Shared/LoopbackServer.swift) binds a loopback
   port and serves the redirect itself, exactly as the CLIs do. It is bound to
   127.0.0.1 only and lives for one sign-in attempt.

### GitHub Copilot: device code

Copilot uses GitHub's OAuth device flow (RFC 8628) with the public client id of
the Copilot editor plugins (`Iv1.b507a08c87ecfe98`, the same one copilot.vim
uses). The app shows a short code and copies it, opens
`github.com/login/device` in `ASWebAuthenticationSession`, and polls
`github.com/login/oauth/access_token` until the user approves "GitHub Copilot
Plugin". Closing Safari stops the poll; the code stays valid for 15 minutes.
The client is a GitHub App, so the token carries no OAuth scopes and has no
refresh cycle. A token for an account without Copilot is discarded at connect.

### Scopes are kept minimal

Claude is asked for **`org:create_api_key user:profile`** and nothing else. The
server does not grant the first, so the issued token carries `user:profile` alone:
enough to read usage, **not** enough to send prompts or spend your allowance.

### Request details that are easy to get wrong

| Detail | Requirement |
|---|---|
| `state` | **32 bytes** (43 base64url chars). A 16-byte state makes Claude return "Invalid request format". |
| `org:create_api_key` | Must be **requested** for Claude or authorize fails — but it is never granted. |
| Refresh `scope` | Replay the **granted** scope from the token response, not the requested list, or 400 `invalid_scope`. |
| `anthropic-beta` | Send on the code exchange, **not** on refresh. |
| `User-Agent` | Required — some token hosts are Cloudflare-fronted and 403 unrecognised clients with `error code: 1010`. |
| Refresh token | **Rotates on every use** — persist the new one or the next refresh fails. |

Claude's access token lasts ~8h; the refresh chain lasts ~29 days and is
**absolute, not sliding**, so a full re-login is due roughly monthly.

## Onboarding

First launch shows three pages — what the app does, how credentials are handled,
then the provider list — and **does not** force a sign-in. Finishing with nothing
connected is supported: the dashboard has an empty state and Settings can add
providers at any time.

## App structure

A three-tab bar: **Home** (the provider dashboard), **Settings** (connect /
disconnect providers, refresh cadence, alert threshold, delete all data) and
**About** (version, support and feedback links, the tip jar, privacy policy,
terms, and a "Privacy & connections" screen detailing exactly what each provider
is asked for).

`App/About/Links.swift` holds every outbound URL.

The support prompt first appears once the app has proved useful — a provider
connected and at least four cold launches — then at most once a month on a
jittered 25–40 day schedule. Tapping through to a support link, or leaving a tip,
defers the next ask by roughly a year.

### Tip jar

`About → Support this app → Leave a tip` offers three **consumable** in-app
purchases. They unlock nothing: there is no paid tier, no entitlement to check
and nothing to restore, which is why `TipJar` derives no state from StoreKit —
consumables never appear in `Transaction.currentEntitlements`. The only thing
recorded is a local `hasTipped` flag that stops the support prompt asking, and
**Delete all data** clears it.

`AIUsageLimits.storekit` lets the flow be exercised in the simulator without a
sandbox account. It is wired into the scheme's **Run** action only, so it never
reaches a release build.

## Deleting your data

**Settings → Delete all data** clears every provider credential from the Keychain
(including a sweep for items written by older builds), every cached reading, the
prompt schedule and all preferences — then resets onboarding so the next launch
starts fresh. Individual providers can be disconnected from their own row. Nothing
is ever sent off-device, so this erases everything the app holds.

## Widgets

| Widget | Shows |
|---|---|
| **All Providers** | every connected provider, one summary bar each |
| **Single Provider** | one provider in full detail — every bucket with reset times, plus credits |

Both show an "Updated HH:MM" footer that turns orange when cached values are being
shown, so a stale number is never mistaken for a live one. Families: small,
medium, large, and the accessory rectangular / inline / circular Lock Screen sizes.

The widget **never refreshes tokens** — app and widget share one Keychain item and
refresh tokens rotate on use, so both renewing would strand one with a dead token.

## Build

Requires **Xcode 26+** and [XcodeGen](https://github.com/yonaskolb/XcodeGen)
(`brew install xcodegen`).

```sh
xcodegen generate
open AIUsageLimits.xcodeproj      # then ⌘R
```

Or from the command line:

```sh
xcodebuild build -project AIUsageLimits.xcodeproj -scheme AIUsageLimits \
  -destination 'generic/platform=iOS' -configuration Debug CODE_SIGNING_ALLOWED=NO
```

`project.yml` is the source of truth; the `.xcodeproj` is committed so CI can build
without running XcodeGen first. Regenerate and commit it after editing
`project.yml`. **Change `DEVELOPMENT_TEAM` in `project.yml` to your own team** to
run on a device.

## Layout

```
App/
  AIUsageLimitsApp.swift, ContentView.swift, RootTabView.swift, UsageStore.swift
  Onboarding/   first-run flow
  Connect/      ASWebAuthenticationSession driver, connect row, API-key sheet
  Dashboard/    provider cards + bars
  Settings/     provider management, preferences, delete all data
  About/        links, support prompt, tip jar, "Privacy & connections"
Shared/         compiled into both app and widget
  Constants.swift        app group / keychain ids + preferences
  LoopbackServer.swift   on-device 127.0.0.1 listener for OAuth redirects
  Providers/             the provider protocol, registry and implementations
Widget/         both widgets
```

Adding a provider means conforming to `UsageProvider` and adding a `ProviderID`
case — onboarding, Settings, the dashboard and the widgets all enumerate the
registry. Four auth styles are supported: `.oauth` (loopback PKCE),
`.browserPoll` (approve in the browser, then poll — Cursor has no redirect to
catch), `.deviceCode` (enter a code on the provider's page, then poll — GitHub
Copilot) and `.apiKey`.

## Notes

- **Keychain on Simulator**: access groups behave differently there (no real team
  prefix), so they're omitted under `targetEnvironment(simulator)`. Credential
  sharing between app and widget is only meaningful on a real device.
- **Widget refresh cadence**: iOS throttles timelines; the 30-minute request in
  `timeline(for:in:)` is a hint, not a guarantee.
- **Identifiers**: app `com.stavrop.ailimits`, widget `com.stavrop.ailimits.widget`,
  App Group `group.com.stavrop.ailimits`, Keychain access group
  `<TeamID>.com.stavrop.ailimits.shared`, Keychain service `AIUsageLimits`, widget
  kinds `AIUsageLimitsWidget` / `AIUsageLimitsProviderWidget`.

## Support this project

It's free, has no ads, no tracking and no account — and it takes real time to keep
working, because these endpoints move without warning. Nothing in the app is gated
behind any of the below; there is no paid tier to unlock.

- 💛 **Tip jar, in the app** — About › Support this app › Leave a tip: buy me a
  coffee, a pizza or a book. One-off in-app purchases handled by Apple. They
  unlock nothing; they are just a thank you.
- ☕ **[The same thing on Buy Me a Coffee](https://buymeacoffee.com/stavrop)** —
  outside the App Store, one-off and no account needed.
- ⭐ **[Star this repo](https://github.com/stavrop/ai-usage-limits)** — free, and
  it's how other people find it.
- 🐛 **[Report a bug or request a provider](https://github.com/stavrop/ai-usage-limits/issues)**
  — especially when a provider breaks. You'll usually notice before I do.

## License

[Apache License 2.0](LICENSE) © 2026 Georgios Stavropoulos. See also
[NOTICE](NOTICE). Apache-2.0 is chosen partly for its explicit trademark clause
(§6): the license grants no rights to any of the marks referenced by this project.
