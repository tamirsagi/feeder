# Feeder

A small macOS desktop RSS/Atom reader that behaves like a widget. It floats just above your desktop icons on every Space, grouped by provider and type, and is also available from the menu bar.

It ships with eleven default feeds (Claude, Kubernetes, Argo CD, Flink, GitHub, AWS) and lets you add any RSS 2.0 or Atom feed.

![Feeder in use: switching providers and types, then scrolling the list](docs/feeder-usage.gif)

## Usage

1. Click the menu bar icon to open the feed list (or use the desktop widget).
2. Pick a provider chip (Claude, AWS, Flink, Kubernetes, GitHub, Argo CD; scroll the chip row sideways to reach the rest), then a type chip (All, Releases, Status, Security, News).
3. Scroll the list. Unread items have a dot; incidents from status pages show their state (Update, Resolved).
4. Use the footer to show or hide the desktop widget, refresh, open Settings or quit.
5. In Settings, add your own RSS 2.0 or Atom feed, rename or recolor feeds, and reorder providers.

## Default feeds, providers and types

The provider is the root. Each feed belongs to a provider (Claude, Kubernetes, ...) and has a type inside it, shown in this order: Releases, Status, Security, News. Custom types sort after these; a feed with no type goes to "Other". Providers appear in the order of their first feed in your list, so you can reorder them in Settings.

| Provider | Type | Source | URL |
|---|---|---|---|
| Claude | Releases | Claude Code Releases | https://github.com/anthropics/claude-code/releases.atom |
| Claude | Status | Claude Status | https://status.claude.com/history.rss |
| Claude | News | Claude Blog | https://claude.com/blog/rss.xml |
| Kubernetes | Releases | Kubernetes Releases | https://github.com/kubernetes/kubernetes/releases.atom |
| Kubernetes | Security | Kubernetes CVEs | https://kubernetes.io/docs/reference/issues-security/official-cve-feed/feed.xml |
| Argo CD | Releases | Argo CD | https://github.com/argoproj/argo-cd/releases.atom |
| Flink | Releases | Apache Flink | https://github.com/apache/flink/releases.atom |
| Flink | Releases | flink-kubernetes-operator | https://github.com/apache/flink-kubernetes-operator/releases.atom |
| GitHub | Status | GitHub Status | https://www.githubstatus.com/history.rss |
| AWS | News | AWS What's New | https://aws.amazon.com/about-aws/whats-new/recent/feed/ |
| AWS | News | AWS Containers Blog | https://aws.amazon.com/blogs/containers/feed/ |

A feed with no provider gets one derived from its URL: the host without `www.` (`example.com`), or the owner for `github.com/<owner>/...`.

### Upgrading from an older sources.json

`sources.json` stores `{"defaultsVersion": 4, "sources": [...]}`. Older files still load:

- Plain arrays and version 1 files get a type by URL match (unmatched become "Other") and the missing default feeds are appended, never duplicated (v2).
- Version 2 files get a provider: by URL match on the defaults, else derived from the URL (v3). Nothing is added or removed.
- Version 3 files that follow the Flink operator get Apache Flink releases added before it, and the default name "Flink K8s Operator" becomes "flink-kubernetes-operator" (v4).
- Before the first write of a migrated file, the original is copied to `sources.json.pre-vN` (N = the new version; once; an existing backup is not overwritten).
- Once at version 4, defaults you delete are not added back. Unreadable files are moved to `sources.json.bak`.

## Build and run

Requires macOS 14+ and the Swift toolchain (Command Line Tools are enough, Xcode is not needed).

```sh
scripts/build-app.sh            # builds build/Feeder.app (ad-hoc signed)
scripts/build-app.sh --install  # also copies it to ~/Applications
open build/Feeder.app
```

For development: `swift run Feeder`.

The app has no Dock icon. Use the menu bar icon to show or hide the desktop widget, refresh, open Settings or quit. Drag the widget to move it and drag its edges to resize it; position and size are remembered.

## Using it

- Two rows of horizontally scrollable chips (the mouse wheel scrolls them sideways). Top row: one chip per provider (color dot, unread count); one provider is always selected (the first by default), so feeds are never shown as one long list. Right-click a provider chip to mark all of that provider's items as read. Drag a provider chip onto another to reorder providers; the order is saved and is the same as in Settings. Second row: "All" plus that provider's types, each with an unread count.
- A provider with type "All" shows a small section per type (5 items and "Show N more", which expands the section in place). A provider and type shows one list, newest first, merged across that provider's feeds of that type (the feed name is shown on each row when there is more than one). Releases are the exception: when a provider has several release feeds (Flink: Apache Flink and flink-kubernetes-operator), each feed gets its own sub-section so versions of different projects never mix. Tag titles like `release-1.16.1` show as `1.16.1`. Your selection is remembered.
- Items are grouped on a timeline: "Today", "Yesterday", then weekday + date (with the year for older years); undated items go under "No date".
- Click an item to open it in your browser and mark it read. Right-click for Open, Copy Link, Mark as Read/Unread.
- The check button marks everything in the current scope (a provider, or a provider and type) as read.
- Items from feeds of type Status get an incident badge with the latest state from the status page: red while open (Investigating, Identified, Monitoring, Update), green when Resolved, gray for Postmortem, blue for maintenance. While a provider has an open incident, its chip and its Status chip show a red warning triangle. This reads Atlassian Statuspage `history.rss` feeds (Claude, GitHub); other Status feeds show no badge.
- A failing source shows an inline warning with a Retry button; the other sources keep working.
- Feeds refresh automatically (default every 15 minutes, configurable in Settings) and after the Mac wakes.
- "Keep items for" in Settings (7, 30 or 60 days; default 30) hides items published longer ago than that from lists, unread counts and notifications, and drops their read state. Items without a date are always kept, and so is each feed's newest item, so a feed that posts rarely (flink-kubernetes-operator releases every few months) never goes empty.
- In Settings, right-click a feed row and choose "Copy Feed URL" to copy its RSS/Atom URL.
- Settings ends with an About section: version, a short description, the author (Tamir Sagi, 2026), the feed count and a "Show data folder" link to `~/Library/Application Support/Feeder`.

## Adding feeds

In the UI: menu bar icon > Settings > "Add feed". Paste the feed URL (the name is optional and defaults to the feed's title) pick a provider (left empty it is derived from the URL; the menu lists existing providers) and a type (default News, or Custom…). The URL is fetched and parsed before it is saved. Settings lists feeds grouped by provider: rename, recolor, change provider or type, enable/disable, delete, drag to reorder within a provider, and use the up/down arrows on a provider header to move the whole group.

By file: edit `~/Library/Application Support/Feeder/sources.json` while the app is not running:

```json
{
  "defaultsVersion": 4,
  "sources": [
    {
      "id": "6F0B1C1E-2B7A-4C34-9D0A-0A1B2C3D4E5F",
      "name": "Example",
      "url": "https://example.com/feed.xml",
      "colorHex": "#5B8DEF",
      "isEnabled": true,
      "provider": "Example",
      "category": "News"
    }
  ]
}
```

`id` must be a unique UUID. Read state is stored next to it in `read.json`.

## Tests

```sh
swift run FeederChecks              # parser, dates, stores
FEEDER_LIVE=1 swift run FeederChecks  # also fetches the 10 default feeds
```

These run as a plain executable because `swift test` does not work with Command Line Tools alone: there is no XCTest, and the bundled Swift Testing runtime does not discover tests built by this compiler.

## Layout

- `Sources/FeederCore`: models, RSS/Atom parser, stores, fetch service (no UI).
- `Sources/Feeder`: SwiftUI/AppKit app (desktop panel, menu bar, settings).
- `Tests/FeederChecks`: test runner.
- `scripts/build-app.sh`: app bundle builder.

## Limitation

This is not a WidgetKit widget, so it does not appear in the macOS widget gallery or Notification Center. WidgetKit extensions require Xcode and a signing identity. Feeder is a regular (menu bar) app whose window behaves like a desktop widget.

## Releases

Pushing a tag like `v1.0.0` runs `.github/workflows/release.yml`, which runs the checks, builds `Feeder-<version>.dmg` and attaches it to a GitHub release.

The icon is generated by `swift scripts/make-icon.swift` into `Resources/AppIcon.icns`.

To build the DMG locally: `VERSION=1.0.0 scripts/build-dmg.sh` (output: `dist/`).

The app is ad-hoc signed, not notarized. On first launch, right-click the app and choose Open (or run `xattr -dr com.apple.quarantine /Applications/Feeder.app`).
