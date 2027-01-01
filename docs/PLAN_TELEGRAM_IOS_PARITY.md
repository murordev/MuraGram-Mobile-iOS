# MuraGram Mobile — Full Strict Telegram-iOS-master Port Plan

**Goal:** Port UI and real Telegram MTProto/TL Layer 229 functionality strictly 1:1 from `проекты-примеры/Telegram-iOS-master` into `MuraGramMobile` (ObjC MRC + C99 core, iOS 5.1–27, `armv7` + `arm64`).

**Constraint:** Exact visual proportions, colors, fonts, spacing, corner radii, icon badge shapes, section orders, and behaviors from `Telegram-iOS-master` without custom modifications. Maintain `-fno-objc-arc`, zero Storyboards/XIBs/Auto Layout, C99 core (`make test` with `-Wall -Wextra -Werror`), and Theos `iphone:clang:9.3:5.1`.

---

## Wave 1 — Parallel Implementation (8 Disjoint Agents)

### Task A — Design Tokens & Shared Image Cache
- Files: `app/theme/MGTheme.h/.m`, `app/ui/MGBubbleCache.h/.m`
- Port exact `DefaultDayPresentationTheme` / `DefaultDarkPresentationTheme` colors (list bg, blocks bg, pinned row bg, separators, systemRed badges, muted badges, destructive, draft red, highlighted bg).
- Update `settingsCardImageFirst:last:` corner radius `16 -> 26 pt`.
- Update `settingsBadgeIcon:badgeColor:` shape from circle to **30x30 pt rounded square (`r = 8.0`)** with diagonal gradient sheen + white glyph.
- Add `settingsBadgeIcon:gradientColors:` and `archiveAvatarImagePinned:`.

### Task B — Exact `TabBarComponent` + `TelegramRootController`
- Files: `app/features/tabs/MGMainTabController.h/.m`
- Order: **Contacts → Calls → Chats (initial) → Settings** (no separate Profile tab).
- Floating capsule: `height = 62`, `cornerRadius = 31`, `sideInset = 21`, `bottomInset = MAX(21, safe.bottom - 13)`.
- Liquid Lens active pill (`inset = 4`, `h = 54`, `r = 27`), drag-to-scrub gesture, spring `0.4s`, lift expand `+4 pt` / `1.15x`.
- Unselected `#000`/`#FFF`, selected accent, `medium/semibold 10 pt`, `7 pt` bottom inset, `systemRed` capsule badge (`medium 12 pt`, compact numeric strings).

### Task C — Full `CallListUI` Port
- Files: `app/features/calls/MGCallsViewController.h/.m`
- Plain `.tab` and blocks `.navigation` modes.
- Segmented glass title (`All` / `Missed`, `h = 44`, `lensInset = 3`, `medium 15 pt`).
- Nav bar states: Normal (`Edit`, New Call icon), Editing (`Delete All` menu For Me / For Everyone, `Done`), Empty (hidden).
- Dynamic rows (`verticalInset = 8`, `40 pt` avatar / `30 pt` conference avatars, outgoing icon at `leftInset - 79`, `Info` button at trailing `12 pt`, missed title `#FF3B30`/`#EB5545`), grouping, relative dates, duration, swipe Delete with 3-option AlertSheet, exact empty state (`148x148`, `16 pt`, `Start a New Call`).

### Task D — Full `ContactListUI` Port
- Files: `app/features/contacts/MGContactsViewController.h/.m`
- Plain list (`#FFF`/`#000`), `Sort` (left) + `Add (+)` (right), collapsible glass search pill (`44 pt`, `r = 22`).
- Single action row: **Invite Friends** (`50 pt`, `17 pt medium`, no badge).
- Persistent Sort menu (`By Last Seen` / `By Name`).
- `29 pt` letter headers (`A-Z`, `#`) + `20 pt` right alphabetical index bar (`11 pt bold`, haptic pan scrub) in By Name mode.
- `~52 pt` rows, `40x40` avatar at `x = 15`, `17 pt` regular+medium name, `13 pt` status, separator `x = 65` to `width - 16`.
- Add Contact flow, multi-select delete toolbar, cloud + global search.

### Task E — Main `Settings` + `Edit Profile` + Local Search
- Files: `app/features/settings/MGSettingsViewController.h/.m`, `app/features/settings/MGEditProfileViewController.h/.m`
- Exact `PeerInfoSettingsItems` / `SettingsRows` layout: `120x120` avatar, `28 pt semibold` name, `17 pt regular` status, collapsing header on scroll, QR pill left, Search + Edit pills right (`44 pt`).
- Cards `r = 26`, side margin `16`, gap `16`, bottom `24`, `30x30 r = 8` rounded square icons with exact Telegram hex palette.
- Sections: `myProfile`, `shortcuts` (Saved Messages, Recent Calls, Devices, Chat Folders), `advanced` (Notifications & Sounds, Privacy & Security, Data & Storage, Appearance, Power Saving, Language), `support` (About, FAQ, Tips).
- Log Out moved into `MGEditProfileViewController` (with First Name, Last Name, Bio 70-char, `@username` check/save, Phone).

### Task F — Settings Subscreens (Notifications, Privacy, Blocked, Data & Storage, Folders, Stickers)
- New files:
  - `app/features/settings/MGNotificationsViewController.h/.m`
  - `app/features/settings/MGPrivacyViewController.h/.m`
  - `app/features/settings/MGBlockedPeersViewController.h/.m`
  - `app/features/settings/MGDataAndStorageViewController.h/.m`
  - `app/features/settings/MGFoldersViewController.h/.m`
  - `app/features/settings/MGStickersViewController.h/.m`

### Task G — Full `ChatListUI` Port
- Files: `app/features/chats/MGChatListViewController.h/.m`
- Pinned glass capsule folders bar (`40 pt`, `lensInset = 3`, `medium 15 pt`, unread badges per folder).
- Pull-down collapsible glass search bar (`54 pt` scroll height, `44 pt` pill, `r = 22`) with filter pills (`Chats`, `Global`, `Messages`).
- `ChatListItem` geometry: `60x60` avatar at `x = 16`, text at `x = 86`, right inset `16`, `semibold 16` title, `regular 15` preview, `regular 14` date, `semibold 12 monospaced` `20 pt` unread pill.
- Pinned background (`#F7F7F7` / `#1C1C1D`), full-width separators after pinned & archive rows, outgoing checkmarks (`✓`/`✓✓`), gradient Archive row with unread badge, `Edit`/`Done` + **Compose** button + Search toggle.
- Leading/trailing swipe actions (Read/Unread, Pin/Unpin, Mute/Unmute, Archive/Unarchive, Delete) + long-press context menu.

### Task H — Core C99 MTProto + `MGSession` Backend
- Files: `core/client/mg_client.h/.c`, `app/bridge/MGSession.h/.m`
- Implement TL Layer 229 RPCs: call history (`messages.search` + `inputMessagesFilterPhoneCalls`, `messages.deletePhoneCallHistory`), notify settings (`account.getNotifySettings`/`updateNotifySettings`/`resetNotifySettings`, `getContactSignUpNotification`/`setContactSignUpNotification`), privacy (`account.getPrivacy`/`setPrivacy`, `getGlobalPrivacySettings`/`setGlobalPrivacySettings`, `getAccountTTL`/`setAccountTTL`, `messages.getDefaultHistoryTTL`/`setDefaultHistoryTTL`, `account.getContentSettings`/`setContentSettings`), blocked peers (`contacts.getBlocked`/`block`/`unblock`), profile (`account.updateProfile`, `account.checkUsername`, `account.updateUsername`), dialog actions (`messages.toggleDialogPin`, `messages.markDialogUnread`, `messages.deleteHistory`, `messages.updateDialogFilter`), stickers (`messages.getAllStickers`, `messages.uninstallStickerSet`).

---

## Integration Step (After Wave 1)
- Update `Makefile` to compile all new `.m` files.
- Add all EN + RU localization keys to `resources/en.lproj/Localizable.strings` and `resources/ru.lproj/Localizable.strings`.
- Check `MGIconCatalog.h/.m` and add any missing icon mappings from `resources/Assets/`.
- Run `make test` and Theos `make package ipa`. Fix any compile/link issues to 0 errors.

## Wave 2 — Remaining Telegram-iOS Screens & Deep Parity
- Compose / New Chat / New Group / New Channel (`ComposeControllerNode`).
- `MGProfileViewController` exact `ProfileScreen` header/cards/tabs parity.
- `MGAppearanceViewController` / `MGWallpaperViewController` / `MGAccentColorViewController` / `MGDevicesViewController` / `MGLanguageViewController` / `MGStorageUsageViewController` exact `26 pt` card & font parity.
- `MGChatViewController` remaining `Telegram-iOS` composer/bubble/reaction/search parity.
- `MGAuthViewController` exact `AuthorizationUI` parity.
- Final verification build + unit tests.
