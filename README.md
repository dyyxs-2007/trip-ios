# TRIP for iOS

[![iOS Build & Test](https://github.com/dyyxs-2007/trip-ios/actions/workflows/ios-ci.yml/badge.svg)](https://github.com/dyyxs-2007/trip-ios/actions/workflows/ios-ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](./LICENSE)
[![Platform](https://img.shields.io/badge/iOS-17%2B-lightgrey.svg)](https://developer.apple.com/ios/)

English | [简体中文](./README.zh-CN.md)

A minimalist, native SwiftUI iOS companion client for [itskovacs/trip](https://github.com/itskovacs/trip) — the self-hosted POI Map Tracker and Trip Planner.

> **100% Free · MIT Open Source · Zero Telemetry · Zero Ads · Self-Hosted Only.**
> Connects directly to your own TRIP instance. No proxy servers, no analytics, no paywalls.

## Screenshots

| Connect | Map & POIs | Trip Itinerary | Bookings & Offline PDF |
| :---: | :---: | :---: | :---: |
| ![Connect](./docs/screenshots/01_connect.png) | ![Map](./docs/screenshots/02_map.png) | ![Itinerary](./docs/screenshots/04_itinerary.png) | ![Bookings](./docs/screenshots/05_bookings.png) |

## Why a Native iOS Companion alongside the Web PWA?

TRIP's Angular PWA is great on desktop and mobile browsers, while a native iOS client unlocks system capabilities Safari PWAs cannot offer:

- **True Offline Travel Mode (Multi-Trip Sync)**: Pin one or multiple trips offline — itinerary days, linked POIs, all trip/place/item photos, bookings, packing lists, checklists, and **PDF/image tickets & boarding passes** — viewable via native Apple QuickLook in Airplane Mode. Automatically refreshes silently in the background when connectivity returns and never evicts cached data on flaky signal.
- **View-First Itinerary & On-the-Go Notes**: Horizontal Jump-to-Day bar, day-of-week date headers (`Thu · 2026-11-12`), inline clickable links (`maps://`, Google Maps, `tel:`, `mailto:`), inline item/booking attachments, and quick offline note editing (trip notes, day notes, item comments & list checkoffs queued locally and synced when back online).
- **iOS Share Sheet Extension (`Save to TRIP`)**: Share a place directly from Apple Maps, Google Maps, or Safari. Resolves coordinates and Google short links through your own TRIP server (`/api/completions/...`), picks a category, and saves in seconds.
- **Native Map & Quick Navigation**: Smooth MapKit view with TRIP's signature circular photo pins ringed in category colors, instant filtering (category, favorites, unvisited, dog-friendly), GPS recenter, and one-tap handoff to Apple Maps or Google Maps.
- **Secure Keychain Auth**: Supports standard Username/Password + TOTP 2FA (with single-flight JWT refresh) **and** TRIP API Keys (`X-Api-Token`) so OIDC users (Authelia, Authentik, Pocket ID, etc.) can sign in on day one with zero backend modifications.
- **Native Apple Calendar Subscription**: One-tap `.ics` calendar subscription using TRIP's built-in `/api/trips/calendar/{token}.ics` endpoint.

## Server Compatibility

- Tested against `itskovacs/trip` **v1.50.1** (zero backend changes required).
- Works with HTTPS public domains, reverse proxies, Tailscale/WireGuard, and local LAN HTTP instances.

## Architecture

- **Zero third-party dependencies** — pure Swift 5.9+, SwiftUI (iOS 17+), MapKit, QuickLook, Security (Keychain), and `URLSession` `async/await`.
- `Shared/`: Core `Codable` DTOs aligned 1:1 with `backend/trip/models/models.py`, actor-isolated `TripAPIClient`, `SessionStore` (Keychain), and `OfflineStore` (local JSON + image/attachment binary cache).
- `TripApp/`: Main SwiftUI app (Onboarding, Map & Places, Trips & Offline Hub, Settings) + `PrivacyInfo.xcprivacy` declaring zero tracking and zero data collection.
- `TripShareExtension/`: Native iOS Share Sheet target sharing `Shared/` code.
- `TripKitTests/`: XCTest unit tests verifying upstream v1.50+ JSON schema compatibility.

## Building Locally

Requires Xcode 16+ and [XcodeGen](https://github.com/yonaskolb/XcodeGen):

```bash
brew install xcodegen
xcodegen generate
open TripIOS.xcodeproj
```

Or run tests from the terminal:

```bash
xcodebuild -project TripIOS.xcodeproj -scheme TripApp -destination 'platform=iOS Simulator,name=iPhone 16 Pro' CODE_SIGNING_ALLOWED=NO test
```

## License

MIT — matching [itskovacs/trip](https://github.com/itskovacs/trip).
