# Substack for Kindle

> **Historical design notes.** The app has changed since this plan was written. See the [README](README.md) for current features and installation.

**Open KOReader → Tools → Substack App → browse Home → tap an article → read in KOReader → Back to the same spot.** Tap Save on anything worth keeping. Later, turn off Wi-Fi and read it from Saved.

Give the KOReader plugin its own full-screen interface. Reuse the installed KOReader runtime and the EPUB engine from [amanattar/koreader-substack](https://github.com/amanattar/koreader-substack). Keep normal KOReader launches independent. No companion server or second reader installation.

**Plugin only.** Launch manually from Tools or a mapped action. Switch between the feed and KOReader’s normal EPUB reader within that process. Keep a small snapshot of the visible rows and their position in memory so Back can restore the screen without fetching the feed again. No separate dashboard or ZenOS dependency. Test with the reader’s usual plugins enabled as well as on a clean installation.

## The reading experience

Use three tabs. **Inbox** lists recent subscription posts. **Home** shows articles from the signed-in account’s personalized For You feed in Substack’s order. **Saved** is the library on this Kindle. Put subscription actions on the publication itself.

```text
  Substack                        Refresh    ⋯
  HOME       Inbox       Saved
  ━━━━
  Field Journal                         8 min
  What happens when a river moves        Save
  A town redraws its map every spring.
  ───────────────────────────────────────────
  Paper Trails                         12 min
  The last index maker                  Saved
  Inside a craft that outlived the card catalog.
  ───────────────────────────────────────────
  Small Hours                           5 min
  A city before breakfast                Save
  Walking the bus route at dawn.
```

*Illustrative content. Size the rows for the screen and the reader’s font preference.*

- **Browse.** Drag vertically by any distance and flick to move faster. Keep partial rows visible. Keep the tabs still. Use bold titles, one short excerpt if available, a tappable publication name and a large, separate Save target. Omit missing reading times.
- **Read.** Tap the title or excerpt to open directly in KOReader. Keep font size, margins, dictionary, highlights and page turns. Offer **Back to Home** or **Back to Saved** and **Save offline** in the article menu. Never require a trip through the file browser.
- **Return.** Restore the tab, article ID and its position on screen. Keep the surrounding articles in order. If fresher results arrive, offer **New articles** at the top and wait for a tap before moving anything. If an article disappears, return to its nearest surviving neighbor.
- **Save.** One tap starts the download without opening the article. Show **Saving…**, then **Saved** only when the article can reopen locally. On failure show **Retry** and a short reason. A second tap while saving must not create a duplicate.
- **Read later.** Saved opens immediately, newest saves first, with reading progress where available. A saved article always opens from local storage. Offer **Remove from Kindle** with confirmation. Keep reading position and highlights.
- **Subscribe.** Tap a publication name to see its recent articles and **Subscribe free**. Confirm the publication and explain that subscribing may send email. Show **Subscribed** only after account verification. Keep payments and account management on Substack.

Leave Notes, comments, likes, chat, posting, autoplay, video and podcast-only items out of the interface. A text article with an embedded video can still be worth reading.

## What to reuse and what to change

The [existing beta](https://github.com/amanattar/koreader-substack/blob/main/README.md) already does most of the work after a post is selected. Start from a pinned revision, preserve the MIT license and upstream credits, and ship Substack App as a separately named plugin. Keep Substack Reader installed. Give the app its own module names, actions, preferences, library and temporary EPUB directory. Share only the read-only session file.

| Area | Existing behavior | Planned change |
| --- | --- | --- |
| [Launch and navigation](https://github.com/amanattar/koreader-substack/blob/main/substack.koplugin/main.lua) | Tools or gesture opens the feed. Closing a post returns to the file browser. | Tools and gesture support, direct Home and automatic return to the originating list. |
| [Feed source](https://github.com/amanattar/koreader-substack/blob/main/substack.koplugin/substack_api.lua) | Inbox sorted by newest, default 20 posts. | Add a dedicated Home request, preserve rank, filter articles and continue across batches. |
| [Feed display](https://github.com/amanattar/koreader-substack/blob/main/substack.koplugin/substack_feed.lua) | Swipes page through an already loaded list. | Keep swiping into prefetched batches. Add excerpts and one-tap Save. |
| [Offline library](https://github.com/amanattar/koreader-substack/blob/main/substack.koplugin/substack_db.lua) | Opening normally caches the body and images. Saved lists online bookmarks. | Make keeping an article explicit. Leave existing downloads in Substack Reader. Keep online bookmarks separately accessible from the menu. |
| [EPUB engine](https://github.com/amanattar/koreader-substack/blob/main/substack.koplugin/substack_native.lua) | Builds local EPUBs, recognizes owned files and cleans up abandoned ones. | Keep the renderer, stable article paths, cleanup and default reading time tracking. Keep articles out of recent books. |
| [Account access](https://github.com/amanattar/koreader-substack/blob/main/substack.koplugin/substack_client.lua) | Local session file and read-only HTTP requests. | Reuse sign-in. Isolate any verified subscription write from ordinary reads. |

## Connecting a Substack account

Use the existing plugin’s local cookie method for the first release. Skip email and password prompts. An upgrade should find the existing session in `koreader/settings/substack_cookie.txt` without copying it or asking the reader to sign in again.

- **Existing session.** Open cached Home immediately and check the session during the first refresh. Avoid an extra network request at launch. If Wi-Fi is down, keep the session and show **Offline**.
- **New Kindle.** Show **Connect Substack**, a QR code labeled **Scan for setup instructions**, a short link to the same guide and **Check connection**. Keep the existing USB setup available without a phone. The guide is read-only and never asks for credentials. Offer **Try a sample** and **Open Saved** without sign-in.
- **Expired session.** Show **Reconnect** only for a confirmed authentication failure. Keep Saved available. Explain that signing out locally removes the shared sign-in for the plugin too.
- **QR pairing experiment.** A phone opening a setup page cannot automatically share its Substack login with the Kindle. Investigate whether Substack offers an authorized device approval flow. Only offer **Sign in with phone** if a test device can complete that flow. Keep the session cookie out of QR codes, URLs, helper sites, logs and release packages.

Test an upgrade, a fresh install, an expired session and an offline restart with saved articles. Confirm the setup QR contains only the public guide URL.

## Build in this order

### 1. Prove personalized Home and plugin access

**Test responsiveness first.** Use a local sample feed and real EPUBs on the target Kindle. Swipe through several screens, open an article, change font size and margins, then return with one Back action. Repeat ten times. Compare swipes with a normal KOReader page turn and article opens with a similar local EPUB. Check for extra screen flashes, lost taps and slower returns over time. Fix delays here before adding network requests.

**Home.** Substack [distinguishes Home discovery from the subscription queue](https://support.substack.com/hc/en-us/articles/19291693034004-Getting-started-on-the-Substack-app). Using a test account, compare a signed-in For You response with the visible Home feed in the same session. Verify how it represents articles, linked posts, access status and continuation. Follow at least three batches. Record only synthetic examples of the shapes for regression tests. The exact request and pagination mechanism are unverified.

- Keep readable posts and resolve a restack to its underlying article when available. Drop the social wrapper. Deduplicate by stable post ID, with canonical URL as fallback. Preserve first occurrence. Bypass the existing date sort and total post limit.
- If a batch contains only Notes, continue within a small request budget. Stop on a repeated continuation token or the actual end. Offer **Load more** if the budget runs out.
- If Home fails, keep the last good Home snapshot and show **Retry**. Offer the existing **Inbox** under its own name. A newest-first inbox does not satisfy the personalized Home milestone.

**Launch.** Register Substack App as a KOReader Tools item and action. Leave normal startup unchanged. Return to the previous book directory when the feed closes.

**Pass when** both Substack plugins coexist. Back restores the same scroll position and leaving the plugin returns to KOReader. Reading an article updates KOReader and ZenOS time without appearing as a recent book.

### 2. Make browsing feel fast on e-ink

- Paint the last good Home list before attempting network access. Keep only display fields, identifiers and navigation state. Fetch the next batch when two screens remain. Avoid downloading article bodies and thumbnails while browsing.
- Move network work out of the current blocking busy dialog. Test a single background worker on the device. Prioritize taps over prefetch, coalesce duplicate requests and discard late responses from an old account or refresh. Pause speculative work on sleep, disconnect or exit.
- Keep a bounded window of rows in memory and page older metadata from local storage. Update just the affected row when a save completes. Use one settled redraw per swipe, with no inertial animation. Tune full refresh frequency against visible ghosting.
- Start with text-first opening. Offer inline images as an option with the existing size limits. Label a text-only copy if an image fails. Never block the feed waiting for images.
- On a tap, highlight the selected row immediately. Allow Back to cancel a slow open. If the feed already includes the complete authorized article, reuse it in memory for the visible rows. Otherwise fetch the text on demand. Keep the full KOReader EPUB controls in either case.

**Measure on hardware.** Time menu tap to usable cached Home separately from in-session actions. For each article, measure the network wait, EPUB creation, reader layout and return to the feed separately. Repeat with Wi-Fi off for Saved. Use an external recording to check when the screen actually settles. A cached swipe, Back and opening a saved post must make zero required network requests. Test a stalled refresh while swiping and a slow article request followed by Back. A late response must never reopen a canceled article.

**Pass when** a reader can browse at least 60 distinct articles on a sufficiently populated account, including sparse batches, without duplicate rows or position jumps. With Wi-Fi stalled, swiping cached rows and switching to Saved must still work. Measure cold launch, cached swipe, online open and offline open separately on the Kindle.

### 3. Finish the reading loop and offline library

| User action | Durable article data | Temporary EPUB |
| --- | --- | --- |
| Open from Home | Keep the body only for the active reading session unless explicitly saved. | Build it under the existing private directory. |
| Save from Home or while reading | Store the body, metadata and included images together in SQLite. Reuse the active article when possible, even if Wi-Fi has dropped. | Saving from Home does not open the reader. |
| Open from Saved | Read the stored copy without a network or sign-in check. | Rebuild at the same stable path so KOReader can find reading data. |
| Close an article | Keep saved content and KOReader sidecars. Release unsaved session content. | Remove only the owned EPUB and its history entry after the reader closes. |
| Remove from Kindle | Delete that local download only. Leave online bookmarks unchanged. | Defer removal of an open file until close. |

Use a small saved-items index keyed by account and post ID with save time and download status. Commit the ready state with the article data after validation. Preserve the previous good copy on failure. Never mark a paywall preview or empty response as a full offline article. Show **Preview** when known and respect account access.

Keep the current session file local and out of logs. Expired sign-in must not lock the owner out of downloads. Isolate account changes so a new account never inherits another reader’s library. Keep the two readers’ libraries independent. Separate **Clear feed cache** from removing saved articles.

**Pass when** saving from the list and from an open article both work. Restart in airplane mode, reopen both, change font size, add a highlight, close and reopen. Verify progress and highlights survive, unsaved bodies are gone, and the saved copies survive cache clearing. Test low storage, interrupted downloads, sleep, reload and crash recovery. Never delete an unrelated book.

### 4. Add free subscriptions and package for Kindle

[Following and subscribing are different actions](https://support.substack.com/hc/en-us/articles/18261513315348-How-does-following-work-on-Substack). Verify a supported free subscription flow on a test publication before enabling direct changes. Recheck membership after confirmation. If the outcome is uncertain, check status before retrying. Do not queue account changes offline. If direct subscription is unreliable, show a QR code and short link to the publication’s official subscribe page, then refresh membership on return.

Extend the [existing offline tests](https://github.com/amanattar/koreader-substack/blob/main/CONTRIBUTING.md) with mixed Home data, repeated pages, rank preservation, save failures and navigation restoration. Package only the plugin with upgrade and rollback instructions. Record the Kindle model, firmware, launcher and KOReader version for each physical test. Claim compatibility only for configurations that pass.

## First demo

Launch **Substack App** from KOReader Tools. Swipe past article 20 in personalized Home. Save one article without opening it. Read the next one, enlarge the type and go back. The same two rows should still be visible. Turn off Wi-Fi, restart, open Saved and read the first article. Exit and open KOReader normally. The previous book should still be there.
