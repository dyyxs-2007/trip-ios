# TRIP for iOS

[![iOS Build & Test](https://github.com/dyyxs-2007/trip-ios/actions/workflows/ios-ci.yml/badge.svg)](https://github.com/dyyxs-2007/trip-ios/actions/workflows/ios-ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](./LICENSE)
[![Platform](https://img.shields.io/badge/iOS-17%2B-lightgrey.svg)](https://developer.apple.com/ios/)

[English](./README.md) | 简体中文

为自托管地图标记与行程规划工具 [itskovacs/trip](https://github.com/itskovacs/trip) 打造的极简原生 SwiftUI iOS 伴生客户端。

> **100% 免费 · MIT 开源 · 零遥测 · 无广告 · 纯自托管。**
> 直接连接你自己的 TRIP 服务器，无中转代理、无埋点追踪、无任何付费墙。

## 实机截图

| 服务器连接 | 地图与兴趣点 | 行程时间线 | 预订与离线 PDF 票据 |
| :---: | :---: | :---: | :---: |
| ![Connect](./docs/screenshots/01_connect.png) | ![Map](./docs/screenshots/02_map.png) | ![Itinerary](./docs/screenshots/04_itinerary.png) | ![Bookings](./docs/screenshots/05_bookings.png) |

## 为什么在 Web PWA 之外还需要原生 iOS 客户端？

TRIP 的 Angular Web / PWA 在桌面和移动浏览器上已经非常顺手，而原生 iOS 客户端补齐了 Safari PWA 无法触达的系统能力：

- **真正的多行程离线旅行模式**：支持一键将单个或多个行程完整缓存至本地——包含每日日程、关联地点、封面/地点/条目全部图片、预订信息、打包/待办清单以及 **PDF/图片机酒票据附件**，飞行模式下可通过 iOS 原生 QuickLook 直接预览；弱网断连绝不冲掉本地缓存，恢复联网后自动后台静默刷新。
- **查看优先的行程体验与路上随手记**：顶部横向 Jump-to-Day 天数快捷跳转条、带星期的日期头（`Thu · 2026-11-12`）、条目内嵌可点击路线/电话/邮件链接（`maps://`、`tel:`、`mailto:`）与附件、以及支持离线队列的随手笔记与清单勾选（无网先落本地，联网自动回写同步）。
- **iOS 系统分享扩展（`Save to TRIP`）**：在 Apple 地图、Google Maps 或 Safari 中看到想去的地点，点击系统“分享 → Save to TRIP”，自动调用你自己的 TRIP 服务端（`/api/completions/...`）解析坐标与短链，选择分类即可秒速收藏。
- **原生地图与一键导航**：基于原生 MapKit 还原 TRIP 标志性的分类彩色圆环图钉，支持分类/收藏/未去/宠物友好筛选、一键定位当前位置，以及一键跳转 Apple 地图或 Google Maps 导航。
- **Keychain 安全认证**：支持常规账号密码 + TOTP 二次验证（含单飞 JWT 自动刷新），同时完整支持 **TRIP API Key（`X-Api-Token`）**，让配置了 OIDC（Authelia、Authentik、Pocket ID 等）的用户零后端改动即可直接登录。
- **一键订阅 Apple 日历**：直接调用 TRIP 内置的 `/api/trips/calendar/{token}.ics` 订阅链接同步至系统日历。

## 服务端兼容性

- 已基于 `itskovacs/trip` **v1.50.1** 实机联调通过（无需对后端做任何修改）。
- 兼容公网 HTTPS、反向代理、Tailscale/WireGuard 组网以及局域网 HTTP 实例。

## 架构概览

- **零第三方依赖** —— 纯原生 Swift 5.9+、SwiftUI（iOS 17+）、MapKit、QuickLook、Security（Keychain）与 `URLSession` `async/await`，代码简洁透明、易于审计。
- `Shared/`：与上游 `backend/trip/models/models.py` 严格对齐的 `Codable` 模型、基于 Actor 的 `TripAPIClient`、`SessionStore`（Keychain）以及 `OfflineStore`（本地快照与图片/附件磁盘缓存）。
- `TripApp/`：主 SwiftUI 应用（服务器引导、地图与地点、行程与离线中心、设置）与声明零追踪零收集的 `PrivacyInfo.xcprivacy`。
- `TripShareExtension/`：与主 App 共享 `Shared/` 模块的原生 iOS 分享扩展。
- `TripKitTests/`：验证上游 `v1.50+` JSON 契约解码兼容性的 XCTest 单元测试。

## 本地构建

需要 Xcode 16+ 与 [XcodeGen](https://github.com/yonaskolb/XcodeGen)：

```bash
brew install xcodegen
xcodegen generate
open TripIOS.xcodeproj
```

或在终端直接运行单元测试：

```bash
xcodebuild -project TripIOS.xcodeproj -scheme TripApp -destination 'platform=iOS Simulator,name=iPhone 16 Pro' CODE_SIGNING_ALLOWED=NO test
```

## 开源协议

MIT License —— 与 [itskovacs/trip](https://github.com/itskovacs/trip) 保持一致。
