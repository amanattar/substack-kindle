# Substack App for Kindle

Browse your Substack feed on a jailbroken Kindle, open articles as EPUBs in KOReader, and save them for offline reading. Tap **×** to return to the same spot in your feed.

**[Download the plugin ZIP](https://github.com/amanattar/substack-kindle/releases/download/v0.3.0-alpha.4/substack-app-v0.3.0-alpha.4.zip)** · [Install](#install-or-update) · [Connect Substack](#connect-an-account) · [Release notes](https://github.com/amanattar/substack-kindle/releases/tag/v0.3.0-alpha.4)

| Home | Reading | Saved |
| :---: | :---: | :---: |
| [![Home feed showing an illustrated article and a Note](assets/screenshots/home.png)](assets/screenshots/home.png) | [![The article open as a reflowable EPUB with the close button in the upper left](assets/screenshots/reader.png)](assets/screenshots/reader.png) | [![Saved articles with filled bookmarks for downloads and down arrows for account bookmarks](assets/screenshots/saved.png)](assets/screenshots/saved.png) |
| Scroll through articles, images and Notes. | Use KOReader fonts, dictionaries and highlights. | Sync bookmarks and choose what to keep offline. |

*Tap a screenshot for full size. Captured in the KOReader desktop emulator at 1236 × 1648, 300 dpi, using fictional posts and sample bookmarks.*

## Install or update

You need [KOReader](https://github.com/koreader/koreader) running on your jailbroken Kindle. This unofficial plugin works alongside the older **Substack Reader**. They share a sign-in file and keep separate downloads. ZenOS is optional.

1. [Download the install ZIP](https://github.com/amanattar/substack-kindle/releases/download/v0.3.0-alpha.4/substack-app-v0.3.0-alpha.4.zip) and extract it on your computer.
2. Exit KOReader and connect the Kindle by USB. If updating, back up the existing `koreader/plugins/substackapp.koplugin` folder to your computer. Leave `koreader/settings` and the older `substack.koplugin` in place.
3. Copy the extracted `substackapp.koplugin` folder into `koreader/plugins/`. Check that `koreader/plugins/substackapp.koplugin/main.lua` exists.
4. Eject the Kindle and open **KOReader → Tools → Substack App**. If the entry is missing, check Plugin management.
5. Try **☰ → Demo feed** without signing in, or [connect your account](#connect-an-account). For quicker access, assign the **Substack App** action to a KOReader gesture or a ZenOS shortcut.

<details>
<summary>Upgrading from the old KUAL launcher edition</summary>

If you used version 0.1.0-alpha.2, also move `extensions/substackapp/` and `koreader/patches/2-substackapp-launch.lua` to your backup. Leave KOReader’s own launcher in place.

</details>

## Browse and read

Choose **☰ → Demo feed** to try 100 numbered posts based on five short fictional stories. Swipe partway through a post, save one and open another. Change the font using the bottom menu. Back or the File browser button above the book should restore the feed. Turn off Wi-Fi and reopen your saved story from Saved.

| Control | What happens |
| --- | --- |
| Home | Notes, photos and articles in personalized order. Swipe up for more. Tap Home to return to the top. |
| Note | Tap the text for the full Note. Tap a photo to enlarge it. For more than two photos, choose a photo number. |
| Heart | Send a like or remove a like immediately. A filled heart indicates Substack reported a like or confirmed a request. |
| Speech bubble | Read the first group of replies and open the reply editor. If unavailable, open the original on a phone by QR. |
| Restack arrows | Review and confirm before publicly restacking on Substack. |
| Share arrow | Display a QR code for the public link. |
| Plus | Write a text Note, then review and confirm before publishing. |
| Search | Find text in loaded items, including author names. Search again to jump to the next match. |
| Refresh | On Home, check up to three new batches for items outside the current list. New items replace the feed. If none are available or the request fails, your current feed and position stay put. |
| × in the article’s upper-left corner | Close this EPUB and return to the same place in the feed. Back does the same. |
| Read | Recent subscription posts from Inbox. Use this if Home is unavailable. |
| Following | Browse publications and mark favorites. |
| Saved | See Kindle downloads first, followed by articles saved on Substack. Tap Refresh to check for changes. |
| Publication name | Open recent articles or scan a QR code to subscribe on your phone when the publication address is available. |
| Bookmark or hold a headline | Download an article and add it to your Substack bookmarks. A filled bookmark means the download is ready. Notes and demo stories stay local. |
| Tools → Substack App → Save article | Keep the current EPUB for offline reading and sync its bookmark. Use this on an older Kindle-only article to add it to Substack. |
| ☰ → Settings | Switch to articles only or toggle feed images, EPUB images, reading time and offline mode. Clear feed lists without losing saves. The post limit applies to the original post lists, independently of Home. |

**On Substack** means the title is in your account. Open it on Wi-Fi or tap the down arrow to keep a copy on this Kindle. **Substack · Offline** means both copies are ready. Tap the filled bookmark and confirm to remove only the download. Removing a bookmark on your phone leaves the Kindle copy available. A refresh never deletes a download.

**Sync pending** means the local copy is ready but the account save is unconfirmed. Reopen the app or refresh Saved on Wi-Fi to retry. The app checks your bookmarks first and retries only missing saves under the same sign-in. If you replace the session file, use **Save article** to send any pending items under the new sign-in. Saved fetches up to 50 pages of 20 articles. A failed or incomplete refresh keeps the previous list.

The heart sends a real account action. Posting a Note, replying and restacking require a second tap to confirm. These social actions have no automatic retry. If a request times out, check Substack before repeating it. Some Note feeds omit your own reaction, so a heart can differ from the phone after refresh. Subscription changes open on the phone. This build does not play podcasts or videos or include chat or activity.

Home caches Note text and display information. Thumbnails load separately while browsing. Up to 48 compressed previews are kept in a separate SQLite cache. Clearing feed data removes them. For reliable offline reading, save an item explicitly. Saved Notes include supported photos, up to 12 images and 6 MiB total. EPUB images for articles default to on unless previously disabled.

## Returning from an article

Tap the upper-left **×** to return to your place in Home, Read or Saved. Inside a Substack EPUB, the × takes priority over the top-left tap gesture. Other books keep their normal controls. **Back** and **Tools → Substack App → Back to feed** are alternate exits. If ZenOS Home is showing, tap the Substack App shortcut again to recover the feed.

## Reading time and library

**Count reading time** is on by default for newly opened articles. Enable KOReader’s Reading statistics plugin and leave ZenOS incognito mode off for tracking. KOReader’s page-time thresholds still apply. ZenOS reads the same statistics database. The plugin never writes directly to it.

The temporary EPUB lives inside the plugin’s private settings directory. While it is open, the plugin skips adding it to recent books and updating the previous book’s timestamp. Closing it removes the temporary file. Saved content stays in the plugin’s SQLite library. Article titles may still appear in reading statistics and contribute to document counts there. The plugin keeps earlier statistics and highlights intact.

## Connect an account

An existing sign-in in `koreader/settings/substack_cookie.txt` is reused. Otherwise choose **Connect Substack → Scan USB setup guide** for the [original plugin’s setup instructions](https://github.com/amanattar/koreader-substack#4-connect-substack). The full-screen QR opens the USB instructions. Scanning alone cannot sign in on the Kindle. After USB setup, eject and reopen the app. Use **Check connection** or the Home refresh button to retry. A failed Home request leaves Inbox available separately in the menu.

The session file is plain text and grants access to the account. Keep it private. Never send it in chat or bug reports. The app contacts Substack directly over HTTPS. Image requests omit the session. A verified paid subscription is still required for restricted posts. Substack can change its unofficial endpoints or return incomplete previews. The app rejects known preview flags but cannot identify every partial post.

This alpha is for **one account on a personal Kindle**. Removing the shared session file disconnects both readers. Leave it in place when uninstalling only Substack App. Downloads and feed data stay on the device after disconnecting. Before giving the device to someone else or changing accounts, privately back up and remove this plugin’s settings, caches, database and reading data. Existing downloads remain in Substack Reader. Substack App stores compact account bookmarks in `substackapp_saved_cache.json`. Pending bookmark requests are stored with downloads and tied to a fingerprint of the sign-in.

On close, the plugin removes its temporary EPUB and history entry. Saved bodies and images remain in `koreader/settings/substackapp_cache.sqlite3`. Reading data, including highlights, may remain in KOReader sidecars even for unsaved posts. The plugin sweeps abandoned temporary files on its next launch. A disconnected or expired account still has access to previously saved articles.

## Roll back

Exit KOReader and remove only `koreader/plugins/substackapp.koplugin`. Restore the three backed-up launcher edition entries together if rolling back. Substack Reader stays installed. Substack App stores its data under the `substackapp_` prefix in KOReader settings. If you retained a backup of your settings, store it privately.

## Development

Based on [amanattar/koreader-substack at a34fcde](https://github.com/amanattar/koreader-substack/tree/a34fcde807be91caf15a20fc65cb5796c11184cf). See [credits](CREDITS.md), [MIT license](LICENSE.txt) and [design plan](PLAN.md). The plan records the early design and differs from the current app.

```sh
python3.12 -m venv .venv
.venv/bin/python -m pip install -r tests/requirements.txt
.venv/bin/python tests/run.py
luajit tests/jobs.lua
.venv/bin/python tools/build.py
```

Use a physical Kindle to check e-ink refresh behavior and ZenOS integration. The Python suite runs Lua 5.1 with simulated device and network APIs, real SQLite, and EPUB ZIP/XML validation. The separate worker test needs LuaJIT 2.1 with string.buffer on macOS or Linux. Packaging writes an install ZIP, source ZIP and checksums under `dist/`. No local settings or account files belong in a release.

Independent community project. Unaffiliated with Substack, Amazon or KOReader.
