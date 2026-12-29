local UIManager = require("ui/uimanager")
local Widget = require("ui/widget/container/widgetcontainer")
local Dispatcher = require("dispatcher")
local Network = require("ui/network/manager")
local Info = require("ui/widget/infomessage")
local Dialog = require("ui/widget/buttondialog")
local Confirm = require("ui/widget/confirmbox")
local Input = require("ui/widget/inputdialog")
local DataStorage = require("datastorage")
local FileManagerUtil = require("apps/filemanager/filemanagerutil")
local lfs = require("libs/libkoreader-lfs")
local util = require("util")
local API = require("substackapp_api")
local DB = require("substackapp_db")
local Bookmarks = require("substackapp_bookmarks")
local Utils = require("substackapp_utils")
local Native = require("substackapp_native")
local Feed = require("substackapp_feed")
local _ = require("gettext")
local Substack = Widget:extend({ name = "substackapp" })
local TITLE = _("Substack App")
local Home = require("substackapp_home")
local Media = require("substackapp_media")
local Social = require("substackapp_social")
local Demo = require("substackapp_demo")
local Jobs = require("substackapp_jobs")
local History = require("substackapp_history")
local QR = require("substackapp_qr")
-- FileManager and ReaderUI create different plugin instances in one Lua process.
local session = { saves = {} }
local guide = "https://github.com/amanattar/koreader-substack#4-connect-substack"

-- Keep data, never a fullscreen input widget, across document switches.
local function snapshot(feed)
    local view = {}
    for _, key in ipairs({
        "mode",
        "pub",
        "rows",
        "offset",
        "status",
        "cursor",
        "visited",
        "posts",
        "origin",
        "followOffset",
        "empty",
        "hint",
        "offline",
        "query",
        "positions",
    }) do
        view[key] = feed[key]
    end
    return view
end

local function activePlugin()
    local reader = package.loaded["apps/reader/readerui"]
    local manager = package.loaded["apps/filemanager/filemanager"]
    local ui = reader and reader.instance or manager and manager.instance
    return ui and ui.substackapp
end

local function shown(widget)
    return not UIManager.isWidgetShown or UIManager:isWidgetShown(widget)
end

local function trace(reason)
    -- Only a fixed reason string, never account data, titles or filenames.
    local logger = require("logger")
    if logger.info then
        logger.info("Substack App:", reason)
    end
end

local function restoreSettings()
    if not G_reader_settings then
        return
    end
    if session.haveBook then
        G_reader_settings:saveSetting("lastfile", session.book)
        G_reader_settings:saveSetting("lastdir", session.directory)
    end
end

local function message(text)
    UIManager:show(Info:new({ text = text, timeout = 4 }))
end
local function label(s)
    return (util.htmlEntitiesToUtf8(tostring(s or "")):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", ""))
end
local function postid(p)
    return Native.key(p) or ""
end
local function shortDate(s)
    local m, d = tostring(s or ""):match("^%d+%-(%d+)%-(%d+)")
    local months = { "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" }
    return m and months[tonumber(m)] and (tonumber(d) .. " " .. months[tonumber(m)]) or ""
end

function Substack:onDispatcherRegisterActions()
    Dispatcher:registerAction(
        "substackapp_open",
        { category = "none", event = "SubstackAppOpen", title = TITLE, general = true }
    )
end
function Substack:init()
    self:onDispatcherRegisterActions()
    self.ui.menu:registerToMainMenu(self)
    if not self.ui.document and (session.returning or session.pendingOpen) then
        session.pendingOpen = nil
        session.returning = false
        restoreSettings()
        session.returnOwner = self
        -- Give ZenOS time to finish constructing its own Home overlays.
        local defer = UIManager.tickAfterNext or UIManager.nextTick
        defer(UIManager, function()
            self:resumeFeed()
        end)
    end
end
function Substack:resumeFeed()
    if session.returnOwner ~= self then
        return
    end
    session.returnOwner = nil
    if not self.closed and session.view then
        trace("resuming feed after reader")
        self:onSubstackAppMain()
    end
end

function Substack:addToMainMenu(items)
    if
        self.article
        or (session.current and self.ui.document and self.ui.document.file == session.current.path)
    then
        items.substackapp = {
            text = TITLE,
            sorting_hint = "tools",
            sub_item_table = {
                {
                    text = _("Back to feed"),
                    callback = function()
                        self:closeArticle()
                    end,
                },
                {
                    text = _("Save article"),
                    callback = function()
                        self:saveReading()
                    end,
                },
            },
        }
        return
    end
    items.substackapp = {
        text = TITLE,
        sorting_hint = "tools",
        callback = function()
            self:onSubstackAppMain()
        end,
    }
end
function Substack:onSubstackAppOpen()
    -- A launcher can outlive the FileManager instance it originally resolved.
    local owner = activePlugin() or self
    if owner.article and owner.ui.document and owner.ui.document.file == owner.article then
        return owner:closeArticle()
    end
    owner:onSubstackAppMain()
    return true
end
function Substack:save()
    if not Utils.saveJSON(self.settings_file, self.settings) then
        message(_("Could not save Substack settings."))
    end
end

-- Don't touch account data during ordinary book opens. Re-read the session
-- file at every launch of the feed and keep it out of the preferences.
function Substack:connect()
    local dir = DataStorage:getSettingsDir()
    self.settings_file = dir .. "/substackapp_settings.json"
    local settings = Utils.readJSON(self.settings_file)
    self.settings = type(settings) == "table" and settings or {}
    if type(self.settings.favourites) ~= "table" then
        self.settings.favourites = {}
    end
    self.settings.post_limit =
        math.min(100, math.max(1, math.floor(tonumber(self.settings.post_limit) or 20)))
    if self.settings.cookie ~= nil then
        self.settings.cookie = nil
        self:save()
    end
    self.api = API:new(Utils.read_txt(dir .. "/substack_cookie.txt"))
    self.db = DB:new(dir .. "/substackapp_cache.sqlite3")
    self.cache = {
        home = dir .. "/substackapp_home_cache.json",
        inbox = dir .. "/substackapp_inbox_cache.json",
        saved = dir .. "/substackapp_saved_cache.json",
        following = dir .. "/substackapp_subscriptions_cache.json",
    }
    self.bookmarks = Bookmarks:new(self.api, self.db, self.cache.saved)
    self.pubdir = dir .. "/substackapp_pub_posts_cache"
    if not lfs.attributes(self.pubdir) then
        assert(lfs.mkdir(self.pubdir))
    end
end
function Substack:online()
    return self.api:hasSession() and not self.settings.debug_offline and Network:isConnected()
end

-- Keep history and statistics independent. KOReader measures page time
-- itself and ZenOS uses the same database. Respect global privacy settings.
local function skipArticleStats() end
function Substack:onDocSettingsLoad(_, document)
    if not document or not Native.owns(document.file) then
        return
    end
    self.detachHistory = History.attach(self.ui, document.file)
    local stats = self.ui.statistics
    if stats and stats.document == document then
        local settings = Utils.readJSON(DataStorage:getSettingsDir() .. "/substackapp_settings.json")
        if type(settings) == "table" and settings.count_reading_time == false then
            stats.onReaderReady = skipArticleStats
            stats.initData = skipArticleStats
        end
    end
end

function Substack:releaseHistory()
    if self.detachHistory then
        self.detachHistory()
        self.detachHistory = nil
    end
end

-- Close through KOReader's document lifecycle, without asking ZenOS to
-- navigate to the library first. The original document still saves stats.
function Substack:closeArticle()
    local ui, path = self.ui, self.article
    if self.closed or not path or self.leaving or not ui.document or ui.document.file ~= path then
        return true
    end
    self.leaving = true
    -- Never replace the UI stack while the triggering tap is propagating.
    UIManager:nextTick(function()
        if self.closed or not ui.document or ui.document.file ~= path then
            return
        end
        trace("article close requested")
        session.returning = true
        local ok = pcall(function()
            ui:onClose()
            ui:showFileManager(path)
        end)
        if not ok then
            self.leaving = nil
            trace("article close interrupted")
            if ui.document and ui.document.file == path and not self.closed then
                session.returning = false
                message(_("Could not close the article. Try Back again."))
            else
                local manager = require("apps/filemanager/filemanager")
                if not manager.instance then
                    manager:showFiles(session.directory or FileManagerUtil.getHomeFolder())
                elseif manager.instance.substackapp then
                    manager.instance.substackapp:onSubstackAppOpen()
                end
            end
        end
    end)
    return true
end

local function attachCloseButton(owner)
    local ui = owner.ui
    local view = ui.view
    if not view or not view.paintTo then
        return
    end
    local screen = require("device").screen
    local BB = require("ffi/blitbuffer")
    local size = screen:scaleBySize(29)
    local pad = screen:scaleBySize(3)
    local touch = screen:scaleBySize(46)
    local original = view.paintTo
    -- Paint after the ZenOS status bar, only on this article's live view.
    view.paintTo = function(v, bb, x, y)
        original(v, bb, x, y)
        if bb ~= screen.bb or owner.leaving then
            return
        end
        local cx, cy = x + pad + math.floor(size / 2), y + pad + math.floor(size / 2)
        bb:paintCircle(cx, cy, math.floor(size / 2), BB.COLOR_BLACK)
        local stroke = math.max(2, screen:scaleBySize(2))
        local half = math.floor(stroke / 2)
        local arm = math.floor(size * 0.22)
        for i = -arm, arm do
            bb:paintRect(cx + i - half, cy + i - half, stroke, stroke, BB.COLOR_WHITE)
            bb:paintRect(cx + i - half, cy - i - half, stroke, stroke, BB.COLOR_WHITE)
        end
    end
    -- KOReader dispatches gestures to child modules before checking its
    -- registered tap zones. Intercept only the close target, before the
    -- user's corner gesture (e.g. page flipping) or ZenOS can consume it.
    local dispatch = ui.handleEvent
    if dispatch then
        ui.handleEvent = function(reader, event, ...)
            local g = event.handler == "onGesture" and event.args and event.args[1]
            if
                g
                and (g.ges == "tap" or g.ges == "double_tap")
                and g.pos
                and g.pos.x >= 0
                and g.pos.x < touch
                and g.pos.y >= 0
                and g.pos.y < touch
                and not owner.closed
                and not UIManager._input_gestures_disabled
            then
                return owner:closeArticle()
            end
            return dispatch(reader, event, ...)
        end
    end
    if ui.registerTouchZones then
        ui:registerTouchZones({
            {
                id = "substackapp_close",
                ges = "tap",
                overrides = {
                    "tap_top_left_corner",
                    "readermenu_tap",
                    "readermenu_ext_tap",
                    "tap_backward",
                    "tap_forward",
                },
                screen_zone = {
                    ratio_x = 0,
                    ratio_y = 0,
                    ratio_w = touch / screen:getWidth(),
                    ratio_h = touch / screen:getHeight(),
                },
                handler = function()
                    return owner:closeArticle()
                end,
            },
        })
    end
end

-- Only the article instance gets a modified return path. Do not change the
-- ReaderUI class, another book's navigation, or the user's last directory.
function Substack:onReaderReady()
    local ui = self.ui
    local path = ui.document and ui.document.file
    if not Native.owns(path) then
        return
    end
    self.article = path
    if self.boundReader == ui then
        return
    end
    self.boundReader = ui
    session.pendingOpen = nil
    trace("article reader ready")
    if session.current and session.current.path == path then
        restoreSettings()
    end
    -- Even an article restored after a KOReader restart needs an exit.
    session.view = session.view or { mode = "downloads", offset = 0, positions = {} }
    if ui.back then
        ui.back.onBack = function()
            return self:closeArticle()
        end
    end
    local original = ui.showFileManager
    ui.showFileManager = function(reader, file, ...)
        if file == path then
            session.returning = session.view ~= nil
            pcall(
                reader.setLastDirForFileBrowser,
                reader,
                session.directory or FileManagerUtil.getHomeFolder()
            )
            original(reader, nil, ...)
            -- Reused file managers do not run plugin init again.
            local manager = package.loaded["apps/filemanager/filemanager"]
            local plugin = manager and manager.instance and manager.instance.substackapp
            if plugin and session.returning then
                session.returning = false
                session.returnOwner = plugin
                UIManager:nextTick(function()
                    plugin:resumeFeed()
                end)
            end
            return
        end
        return original(reader, file, ...)
    end
    attachCloseButton(self)
end
function Substack:onPreserveCurrentSession()
    self.reloading = true
end
function Substack:onCloseDocument()
    self:releaseHistory()
    if self.article and not self.reloading then
        self.finished = self.article
        -- switchDocument marks the outgoing reader as tearing down. Do not
        -- steal the next ordinary book's return to the file manager.
        if not self.ui.tearing_down then
            session.returning = session.view ~= nil
        elseif not self.leaving then
            session.returning, session.view = false, nil
        end
        pcall(self.ui.setLastDirForFileBrowser, self.ui, session.directory or FileManagerUtil.getHomeFolder())
        local history = require("readhistory")
        pcall(history.removeItemByPath, history, self.article)
        if session.current and session.current.path == self.article then
            session.current = nil
            restoreSettings()
        end
    end
end
function Substack:onCloseWidget()
    self:releaseHistory()
    self.closed = true
    -- KOReader has closed the document and flushed the sidecar at this point.
    if self.finished then
        Native.remove(self.finished)
    end
    if self.feed and not self.feed.closed then
        UIManager:close(self.feed)
    end
    self.api, self.bookmarks = nil, nil
end
function Substack:exit(feed)
    if next(session.saves) then
        UIManager:show(Confirm:new({
            text = _("Downloads are in progress. Cancel unfinished saves and leave?"),
            ok_text = _("Cancel downloads"),
            ok_callback = function()
                self:cancelSaves(feed)
                self:exit(feed)
            end,
        }))
        return
    end
    session.feed = nil
    UIManager:close(feed)
    session.view = nil
end

function Substack:onSubstackAppMain()
    local previous = self.feed or session.feed
    if previous and not previous.closed then
        local top = UIManager.getTopmostVisibleWidget and UIManager:getTopmostVisibleWidget()
        if
            previous.owner == self
            and shown(previous)
            and (not top or top == previous)
            and not previous.handoff
        then
            previous:refresh()
            return
        end
        trace("recovering covered or detached feed")
        -- The launcher must always work, even if a ZenOS overlay displaced
        -- the previous feed without delivering CloseWidget to it.
        session.view = session.view or snapshot(previous)
        if shown(previous) then
            UIManager:close(previous)
        else
            previous:onCloseWidget()
        end
    end
    local current = self.ui.document and self.ui.document.file
    if not pcall(self.connect, self) then
        message(_("Cannot open Substack storage. Check free space and the settings folder."))
        return
    end
    if not current and session.current then
        session.current = nil
        restoreSettings()
    end
    session.returnOwner, session.returning, session.pendingOpen = nil, false, nil
    pcall(Native.sweep, current)
    local feed = Feed:new({ owner = self })
    -- Browsing over a book should not extend that book's page timer.
    local stats = current and self.ui.statistics
    if stats and stats.onReadingPaused and stats.onReadingResumed and not stats._reading_paused_ts then
        stats:onReadingPaused()
        if stats._reading_paused_ts then
            feed.pausedBook = stats
        end
    end
    self.feed, session.feed = feed, feed
    UIManager:show(feed)
    local view = session.view
    session.view = nil
    if view and view.rows and view.mode ~= "downloads" then
        for k, v in pairs(view) do
            feed[k] = v
        end
        if not pcall(self.syncSaved, self, feed) then
            trace("saved status unavailable")
        end
        feed:refresh()
    else
        self:loadFeed(feed, view and view.mode or "home", nil, false, view and view.offset, true)
        if view then
            feed.positions = view.positions
        end
    end
    if next(self.bookmarks.pending) and self:online() then
        self:fetchBookmarks(feed)
    end
end

function Substack:syncSaved(feed)
    local saved = {}
    for _, item in ipairs(self.db:list()) do
        saved[item.id] = true
    end
    for _, row in ipairs(feed.rows) do
        if row.post then
            local id = postid(row.post.post or row.post)
            row.cloud, row.pending = self.bookmarks.known[id] ~= nil, self.bookmarks.pending[id] ~= nil
            row.cached, row.saving = saved[id], session.saves[id] ~= nil
        end
    end
end

function Substack:buildRows(mode, pub, data)
    local rows = {}
    if mode == "following" and not pub then
        local subs = data.publications or data.subscriptions or data.follows or data
        local seen = {}
        for _, entry in pairs(subs) do
            if type(entry) == "table" then
                local item = entry.publication or entry
                if type(item) == "table" and item.name then
                    local pid = tostring(item.id or item.subdomain or item.name)
                    if not seen[pid] then
                        rows[#rows + 1] = {
                            pub = item,
                            title = label(item.name),
                            fav = self.settings.favourites[pid] == true,
                        }
                        seen[pid] = true
                    end
                end
            end
        end
        table.sort(rows, function(a, b)
            if a.fav ~= b.fav then
                return a.fav
            end
            return a.title:lower() < b.title:lower()
        end)
        return rows
    end
    local cached = {}
    for _, post in ipairs(self.db:list()) do
        cached[post.id] = true
    end
    local pubs, dates = {}, {}
    for _, v in ipairs(data.publications or {}) do
        pubs[tostring(v.id)] = v
    end
    for _, v in ipairs(data.inboxItems or {}) do
        local id = v.post_id or (v.content_key or ""):match("post:(%d+)")
        if id then
            dates[tostring(id)] = v.saved_at or v.inbox_date or v.content_date
        end
    end
    local posts = data.posts or data
    for _index, entry in ipairs(posts) do
        local p = entry.post or entry
        local id = postid(p)
        local publication = pub
            or pubs[tostring(p.publication_id or entry.publication_id)]
            or entry.publication
            or {}
        if id ~= "" then
            rows[#rows + 1] = {
                post = entry,
                photos = p.photos,
                avatar = p.avatar,
                note = p.note,
                subtitle = label(p.subtitle or p.description),
                byline = label(
                    p.byline or (p.publishedBylines and p.publishedBylines[1] and p.publishedBylines[1].name)
                ),
                words = tonumber(p.wordcount),
                saving = session.saves[id] ~= nil,
                source = {
                    name = label(publication.name or Utils.get_pub_name(entry)),
                    subdomain = publication.subdomain,
                    id = publication.id or p.publication_id,
                },
                title = label(p.title or _("Untitled")),
                publication = label(publication.name or Utils.get_pub_name(entry)),
                subdomain = publication.subdomain,
                date = shortDate(p.post_date or dates[id]),
                sort = tostring(p.saved_at or dates[id] or p.post_date or ""),
                cloud = self.bookmarks.known[id] ~= nil,
                pending = self.bookmarks.pending[id] ~= nil,
                cached = cached[id],
            }
        end
    end
    if mode == "home" or mode == "demo" or mode == "downloads" then
        return rows
    end
    table.sort(rows, function(a, b)
        return a.sort > b.sort
    end)
    while #rows > self.settings.post_limit do
        table.remove(rows)
    end
    return rows
end

local function requestError(err)
    if err == 401 or err == "session" then
        return _("Check substack_cookie.txt and reopen Substack.")
    end
    if err == 403 or err == "content" then
        return _("Check access to this post and your sign-in.")
    end
    if err == 429 then
        return _("Too many requests. Try again later.")
    end
    if err == "size" then
        return _("Response too large. Try a smaller post limit.")
    end
    if err == "connection" then
        return _("Check Wi-Fi, the device clock and KOReader updates.")
    end
    if err == "worker" then
        return _("Substack App could not process the result. Try refreshing.")
    end
    if err == "proxy" then
        return _("HTTP proxies are unsupported.")
    end
    return _("Could not load this item. Check sign-in or try again later.")
end

function Substack:downloads(feed, offset)
    feed.offerSample, feed.cursor = false, nil
    feed.posts, feed.visited, feed.offline = nil, {}, not self:online()
    feed.rows, feed.pub, feed.mode, feed.offset = {}, nil, "downloads", offset or 0
    feed.status, feed.empty, feed.hint =
        feed.offline and _("Offline") or _("Saved articles"),
        _("Nothing saved yet"),
        _("Tap a bookmark to save an article here.")
    local ok, list = pcall(self.db.list, self.db, true)
    if not ok then
        feed.empty, feed.hint = _("Cannot read downloads."), _("Check the offline cache.")
    else
        local localIds = {}
        for _, item in ipairs(list) do
            localIds[item.id] = true
            feed.rows[#feed.rows + 1] = {
                post = { id = item.id, title = item.title, download_key = item.id },
                title = label(item.title),
                subtitle = item.excerpt and label(item.excerpt:gsub("<[^>]*>", " ")),
                publication = label(item.publication),
                subdomain = item.subdomain,
                cached = true,
                cloud = self.bookmarks.known[item.id] ~= nil,
                pending = self.bookmarks.pending[item.id] ~= nil,
                date = item.time and os.date("%d %b", tonumber(item.time)) or "",
            }
        end
        local valid, remote = pcall(self.buildRows, self, "downloads", nil, { posts = self.bookmarks.posts })
        if valid then
            for _, row in ipairs(remote) do
                if not localIds[postid(row.post)] then
                    feed.rows[#feed.rows + 1] = row
                end
            end
        end
        feed.status = (feed.offline and _("Offline") or _("Downloaded")) .. " · " .. #list
        if next(self.bookmarks.pending) then
            feed.status = feed.status .. "   ·   " .. _("Sync pending")
        end
    end
    feed:refresh()
end

-- List endpoints can also return article bodies and account metadata. Persist
-- only the fields used for listing posts, sorting and opening an article.
local function compact(data, following)
    local function publication(v)
        if type(v) == "table" then
            return { id = v.id, name = v.name, subdomain = v.subdomain }
        end
    end
    local result = { publications = {} }
    local pubs = data.publications or (following and (data.subscriptions or data.follows or data)) or {}
    for _, v in pairs(pubs) do
        if type(v) == "table" then
            result.publications[#result.publications + 1] = publication(v.publication or v)
        end
    end
    if following then
        return result
    end
    result.posts = {}
    result.inboxItems = {}
    for _, v in ipairs(data.inboxItems or {}) do
        result.inboxItems[#result.inboxItems + 1] = {
            post_id = v.post_id,
            content_key = v.content_key,
            saved_at = v.saved_at,
            inbox_date = v.inbox_date,
            content_date = v.content_date,
        }
    end
    for _, entry in ipairs(data.posts or data) do
        local v = entry.post or entry
        result.posts[#result.posts + 1] = Home.decorate({
            id = v.id,
            slug = v.slug,
            publication_id = v.publication_id or entry.publication_id,
            title = v.title,
            subtitle = v.subtitle or v.description,
            byline = v.publishedBylines and v.publishedBylines[1] and v.publishedBylines[1].name,
            wordcount = tonumber(v.wordcount),
            publication = publication(entry.publication or v.publication),
            post_date = v.post_date,
            canonical_url = v.canonical_url or v.url,
            language = v.language,
        }, v)
    end
    return result
end

local function bookmarkChanged(ok, err)
    local feed = session.feed
    if not feed or feed.closed then
        return
    end
    local owner = feed.owner
    local updated = pcall(function()
        owner.bookmarks:reload()
        if feed.mode == "downloads" then
            owner:downloads(feed, feed.offset)
        else
            owner:syncSaved(feed)
            feed:refresh()
        end
    end)
    if not updated or not ok then
        message(
            err == 401 and _("Saved offline. Reconnect to Substack.")
                or _("Saved offline. Refresh Saved to retry sync.")
        )
    end
end

function Substack:fetchBookmarks(feed, manual)
    if feed.bookmarkJob or not self:online() then
        return
    end
    local bookmarks = self.bookmarks
    local job = {}
    feed.bookmarkJob = job
    if feed.mode == "downloads" then
        feed.status = _("Syncing with Substack…")
        feed:refresh()
    end
    job.work = function()
        return bookmarks:fetch(compact)
    end
    job.done = function(posts, err)
        if feed.closed or feed.bookmarkJob ~= job then
            return
        end
        feed.bookmarkJob = nil
        local ok, saved = pcall(function()
            return posts and bookmarks:replace(posts)
        end)
        if not ok or not saved then
            if feed.mode == "downloads" then
                feed.status = _("Sync failed · Refresh to retry")
                feed:refresh()
                if manual then
                    message(requestError(err))
                end
            end
            return
        end
        if feed.mode == "downloads" then
            self:downloads(feed, feed.offset)
        else
            self:syncSaved(feed)
            feed:refresh()
        end
        if self:online() then
            local pending = bookmarks.pending
            for id in pairs(pending) do
                bookmarks:send(id, bookmarkChanged)
            end
        end
    end
    Jobs.submit(job)
end

function Substack:onNetworkConnected()
    if
        self.feed
        and not self.feed.closed
        and (self.feed.mode == "downloads" or next(self.bookmarks.pending))
    then
        self:fetchBookmarks(self.feed)
    end
end

function Substack:cancelOpen(feed)
    if not feed.opening then
        return false
    end
    Jobs.cancel(feed.opening)
    feed.opening.row.opening = false
    feed.opening = nil
    feed:refresh()
    return true
end

function Substack:cancelSaves(feed)
    for id, job in pairs(session.saves) do
        Jobs.cancel(job)
        session.saves[id] = nil
    end
    self:syncSaved(feed)
end

function Substack:onSuspend()
    if self.feed then
        self:cancelList(self.feed)
        self:cancelOpen(self.feed)
    end
end

function Substack:cancelList(feed)
    Media.cancel(feed)
    Jobs.cancel(feed.bookmarkJob)
    feed.bookmarkJob = nil
    Jobs.cancel(feed.viewerJob)
    Jobs.cancel(feed.threadJob)
    feed.viewerJob, feed.threadJob = nil, nil
    Jobs.cancel(feed.loading)
    feed.loading = nil
end

function Substack:loadFeed(feed, mode, pub, force, offset, opening, checking)
    if feed.closed then
        return
    end
    self:cancelOpen(feed)
    self:cancelList(feed)
    if mode == "saved" then
        mode = "downloads"
    end
    if force and not pub and (mode == "home" or mode == "downloads") then
        self.api = API:new(Utils.read_txt(DataStorage:getSettingsDir() .. "/substack_cookie.txt"))
        self.bookmarks = Bookmarks:new(self.api, self.db, self.cache.saved)
    end
    feed.query = nil
    feed.attempted = {}
    feed.dragStart = nil
    if not feed.pub and feed.mode ~= mode then
        feed.positions[feed.mode] = feed.offset
    end
    if mode == "downloads" then
        self:downloads(feed, offset)
        if not opening and self:online() then
            self:fetchBookmarks(feed, force)
        elseif force and not self:online() then
            message(requestError(self.api:hasSession() and "connection" or "session"))
        end
        return
    end
    local file = self.cache[mode]
    if pub then
        if type(pub.subdomain) ~= "string" or not pub.subdomain:match("^[%w%-]+$") then
            return message(_("Cannot find this publication."))
        end
        file = self.pubdir .. "/" .. pub.subdomain .. ".json"
    end
    local data = mode == "demo" and Demo.list() or Utils.readJSON(file)
    if type(data) ~= "table" or (mode == "home" and type(data.posts) ~= "table") then
        data = nil
    end
    local ts = file and lfs.attributes(file, "modification")
    local online = self:online()
    feed.mode, feed.pub, feed.offset = mode, pub, offset or 0
    feed.offline = not online
    feed.offerSample = mode ~= "demo" and not self.api:hasSession()
    feed.empty = feed.offerSample and _("Connect your Substack account")
        or mode == "following" and not pub and _("No subscriptions found")
        or _("No articles here yet")
    feed.hint = feed.offerSample and _("Scan the setup guide or try the demo.")
        or _("Refresh or choose Inbox from the menu.")
    feed.status = mode == "demo" and _("Offline demo")
        or feed.offerSample and _("No session")
        or not online and _("Offline")
        or ts and os.date("%d %b   %H:%M", ts)
        or ""
    feed.rows, feed.cursor, feed.posts, feed.visited = {}, nil, nil, {}
    if type(data) == "table" then
        local ok, rows = pcall(self.buildRows, self, mode, pub, data)
        if ok then
            feed.rows, feed.cursor, feed.posts = rows, data.cursor, data.posts
        else
            data = nil
        end
    end
    feed:refresh()
    if mode == "demo" then
        return
    end
    local changed = mode == "home" and data and data.mixed ~= not self.settings.articles_only
    if
        online
        and (force or changed or not data or not ts or (os.time() - ts > 1800 and (opening or not offset)))
    then
        self:fetchList(feed, file, false, force, false, checking)
    elseif force then
        message(requestError(self.api:hasSession() and "connection" or "session"))
    end
end

-- Refresh in place. A failed request must not jump to the top, discard
-- appended pages or replace a usable list with an empty one.
function Substack:refreshFeed(feed)
    if feed.opening or feed.handoff or (feed.loading and feed.loading.manual) then
        return
    end
    if feed.mode == "downloads" then
        return self:loadFeed(feed, "downloads", nil, true, feed.offset)
    end
    if feed.mode ~= "home" then
        return self:loadFeed(feed, feed.mode, feed.pub, true)
    end
    self.api = API:new(Utils.read_txt(DataStorage:getSettingsDir() .. "/substack_cookie.txt"))
    self.bookmarks = Bookmarks:new(self.api, self.db, self.cache.saved)
    if not self:online() then
        return message(requestError(self.api:hasSession() and "connection" or "session"))
    end
    self:cancelList(feed)
    self:fetchList(feed, self.cache.home, false, true, false, false, true)
end

function Substack:more(feed, advance)
    if feed.mode ~= "home" or not feed.cursor or feed.opening then
        return
    end
    if feed.loading then
        if advance and feed.loading.append then
            feed.loading.advance = true
        end
        return
    end
    if not self:online() then
        if advance then
            message(_("Connect to Wi-Fi to load more."))
        end
        return
    end
    self:fetchList(feed, self.cache.home, true, false, advance)
end

function Substack:fetchList(feed, file, append, force, advance, checking, manual)
    local mode, pub, api = feed.mode, feed.pub, self.api
    local cursor = append and feed.cursor or nil
    local savedOffset = feed.offset
    local job = { append = append, advance = advance, manual = manual }
    feed.loading = job
    feed:refresh()
    job.work = function()
        if mode == "home" then
            -- Manual refresh starts at the top, using the old IDs only to
            -- skip repeats. Home.fetch can scan up to three ranked batches.
            return Home.fetch(api, cursor, (append or manual) and feed.posts, self.settings.articles_only)
        end
        local limit = self.settings.post_limit
        local data, err
        if pub then
            data, err = api:getPublicationPosts(pub.subdomain, limit)
        elseif mode == "inbox" then
            data, err = api:getInbox(limit)
        else
            data, err = api:getSubscriptions()
        end
        if
            not data
            or data.errors
            or not (
                data.posts
                or data.publications
                or data.follows
                or data.subscriptions
                or #data > 0
                or not next(data)
            )
        then
            return nil, err or "format"
        end
        return compact(data, mode == "following" and not pub)
    end
    job.done = function(data, err)
        if feed.closed or feed.loading ~= job then
            return
        end
        feed.loading = nil
        local function fail()
            feed.status = err == 401 and _("Reconnect") or _("Refresh failed")
            feed.hint = requestError(err)
            feed:refresh()
            if force or advance then
                message(feed.hint)
            end
        end
        if not data then
            return fail()
        end
        if checking then
            message(_("Connected to the Substack feed."))
        end
        if mode == "home" and not append and #data.posts == 0 and #feed.rows > 0 then
            feed.status = _("No new items")
            feed:refresh()
            return
        end
        if mode == "home" and not append then
            -- Some Home responses omit the viewer's own Note reaction.
            local likes = {}
            for _, previous in ipairs(feed.posts or {}) do
                if previous.note_id and previous.liked then
                    likes[previous.note_id] = true
                end
            end
            for _, post in ipairs(data.posts) do
                if post.note_id and likes[post.note_id] and not post.reaction_known then
                    post.liked = true
                end
            end
        end
        local ok, rows = pcall(self.buildRows, self, mode, pub, data)
        if not ok then
            return fail()
        end
        if append then
            feed.visited[cursor] = true
            if feed.visited[data.cursor] then
                data.cursor = nil
            end
            -- Home.fetch already deduplicated this batch. Keep the current
            -- row objects, their rendered tiles and any pending Save state.
            local posts = feed.posts or {}
            for _, p in ipairs(data.posts) do
                posts[#posts + 1] = p
            end
            for _, row in ipairs(rows) do
                feed.rows[#feed.rows + 1] = row
            end
            data.posts, rows = posts, feed.rows
        end
        if not append and not force and #feed.rows > 0 and feed.offset > 0 then
            feed.status = _("New articles · Refresh")
        else
            if manual then
                feed.offset, feed.visited, feed.attempted = 0, {}, {}
                feed.positions.home, feed.offline, feed.offerSample = 0, false, false
                feed.limit, feed.dragStart, feed.query = nil, nil, nil
            end
            local saved = Utils.saveJSON(file, data)
            feed.rows, feed.cursor, feed.posts = rows, data.cursor, data.posts
            feed.status = saved and os.date("%d %b   %H:%M") or _("Cache unavailable")
            if job.advance and feed.offset == savedOffset and #rows > 0 then
                feed:advanceAfterLoad()
            end
        end
        feed:refresh()
    end
    Jobs.submit(job)
end

function Substack:qr(title, url)
    local ok, widget = pcall(QR.new, QR, { title = title, text = url })
    if not ok then
        UIManager:show(Info:new({ text = url, modal = true }))
        return
    end
    UIManager:show(widget)
end

function Substack:setup()
    local dialog
    dialog = Dialog:new({
        modal = true,
        title = _("Connect Substack"),
        buttons = {
            {
                {
                    text = _("Scan USB setup guide"),
                    callback = function()
                        UIManager:close(dialog)
                        self:qr(_("Scan for the USB setup guide"), guide)
                    end,
                },
            },
            {
                {
                    text = _("Check connection"),
                    callback = function()
                        UIManager:close(dialog)
                        self:loadFeed(self.feed, "home", nil, true, nil, false, true)
                    end,
                },
            },
            {
                {
                    text = _("Close"),
                    callback = function()
                        UIManager:close(dialog)
                    end,
                },
            },
        },
    })
    UIManager:show(dialog)
end

function Substack:publication(feed, pub)
    if not pub or type(pub.subdomain) ~= "string" or not pub.subdomain:match("^[a-z0-9%-]+$") then
        return
    end
    local dialog
    dialog = Dialog:new({
        modal = true,
        title = pub.name,
        buttons = {
            {
                {
                    text = _("Recent articles"),
                    callback = function()
                        UIManager:close(dialog)
                        feed.origin = { mode = feed.mode, offset = feed.offset }
                        self:loadFeed(feed, "following", pub)
                    end,
                },
            },
            {
                {
                    text = _("Subscribe on phone"),
                    callback = function()
                        UIManager:close(dialog)
                        self:qr(
                            _("Scan to subscribe on Substack"),
                            "https://" .. pub.subdomain .. ".substack.com/subscribe"
                        )
                    end,
                },
            },
            {
                {
                    text = _("Close"),
                    callback = function()
                        UIManager:close(dialog)
                    end,
                },
            },
        },
    })
    UIManager:show(dialog)
end

function Substack:toggleFavourite(pub, feed)
    local id = tostring(pub.id or pub.subdomain or pub.name)
    self.settings.favourites[id] = not self.settings.favourites[id] or nil
    self:save()
    self:loadFeed(feed, "following")
end
function Substack:findInFeed(feed)
    local input
    local function find()
        local query = input:getInputValue():lower():match("^%s*(.-)%s*$")
        if query == "" then
            return
        end
        UIManager:close(input)
        local first = feed.query == query and math.floor(feed.offset) + 1 or 0
        feed.query = query
        for step = 1, #feed.rows do
            local i = (first + step - 1) % #feed.rows + 1
            local row = feed.rows[i]
            local text = table.concat(
                { row.title, row.note or "", row.byline or "", row.publication or "", row.subtitle or "" },
                " "
            )
            if text:lower():find(query, 1, true) then
                feed.offset = i - 1
                feed:refresh()
                return
            end
        end
        message(_("No matches in the items loaded here."))
    end
    input = Input:new({
        modal = true,
        title = _("Find in this feed"),
        input = feed.query or "",
        buttons = {
            {
                {
                    text = _("Cancel"),
                    callback = function()
                        UIManager:close(input)
                    end,
                },
                { text = _("Find next"), is_enter_default = true, callback = find },
            },
        },
    })
    UIManager:show(input)
    input:onShowKeyboard()
end

function Substack:options(feed)
    local dialog
    local function option(text, fn)
        return {
            {
                text = text,
                callback = function()
                    UIManager:close(dialog)
                    fn()
                end,
            },
        }
    end
    -- The feed is modal. KOReader stacks ordinary dialogs underneath it.
    dialog = Dialog:new({
        modal = true,
        title = "Substack App",
        buttons = {
            option(_("Inbox"), function()
                self:loadFeed(feed, "inbox")
            end),
            option(_("Substack bookmarks"), function()
                self:loadFeed(feed, "saved")
            end),
            option(_("Following"), function()
                self:loadFeed(feed, "following")
            end),
            option(_("Connect Substack"), function()
                self:setup()
            end),
            option(_("Demo feed"), function()
                self:loadFeed(feed, "demo")
            end),
            option(_("Settings"), function()
                self:preferences(feed)
            end),
            option(_("Close"), function() end),
        },
    })
    UIManager:show(dialog)
end

function Substack:preferences(feed)
    local dialog
    local function option(text, fn)
        return {
            {
                text = text,
                callback = function()
                    UIManager:close(dialog)
                    fn()
                end,
            },
        }
    end
    local function reload()
        self:loadFeed(feed, feed.mode, feed.pub, false, feed.offset)
    end
    local function toggle(key, text, default)
        local enabled = self.settings[key]
        if enabled == nil then
            enabled = default
        end
        return option(text .. "  ·  " .. (enabled and _("On") or _("Off")), function()
            self.settings[key] = not enabled
            self:save()
        end)
    end
    dialog = Dialog:new({
        modal = true,
        title = _("Settings"),
        buttons = {
            option(
                self.settings.articles_only and _("Home · Articles only") or _("Home · Notes and articles"),
                function()
                    self.settings.articles_only = not self.settings.articles_only
                    self:save()
                    self:loadFeed(feed, "home", nil, true)
                end
            ),
            option(
                self.settings.feed_images == false and _("Feed images · Off") or _("Feed images · On"),
                function()
                    self.settings.feed_images = self.settings.feed_images == false
                    self:save()
                    feed:onSetDimensions(feed.dimen)
                end
            ),
            toggle("show_images", _("Download images"), true),
            toggle("count_reading_time", _("Count reading time"), true),
            option(
                self.settings.debug_offline and _("Offline mode  ·  On") or _("Offline mode  ·  Off"),
                function()
                    self.settings.debug_offline = not self.settings.debug_offline
                    if self.settings.debug_offline then
                        self:cancelSaves(feed)
                    end
                    self:save()
                    reload()
                end
            ),
            option(_("Post limit") .. "  ·  " .. self.settings.post_limit, function()
                local input
                input = Input:new({
                    modal = true,
                    title = _("Post limit (1–100)"),
                    input = tostring(self.settings.post_limit),
                    text_type = "number",
                    buttons = {
                        {
                            {
                                text = _("Cancel"),
                                callback = function()
                                    UIManager:close(input)
                                end,
                            },
                            {
                                text = _("Save"),
                                is_enter_default = true,
                                callback = function()
                                    local n = tonumber(input:getInputValue())
                                    if not n or n < 1 or n > 100 or n ~= math.floor(n) then
                                        message(_("Choose 1–100."))
                                        return
                                    end
                                    self.settings.post_limit = n
                                    UIManager:close(input)
                                    self:save()
                                    self:loadFeed(feed, feed.mode, feed.pub, true)
                                end,
                            },
                        },
                    },
                })
                UIManager:show(input)
                input:onShowKeyboard()
            end),
            option(_("Clear feed cache"), function()
                UIManager:show(Confirm:new({
                    text = _("Clear cached lists? Saved articles and highlights will stay on this Kindle."),
                    ok_text = _("Clear"),
                    ok_callback = function()
                        local ok = pcall(function()
                            self:cancelList(feed)
                            Media.clear(self.db)
                            local function remove(path)
                                if lfs.attributes(path, "mode") == "file" then
                                    assert(os.remove(path))
                                end
                            end
                            for _, file in pairs(self.cache) do
                                remove(file)
                                remove(file .. ".part")
                            end
                            for file in lfs.dir(self.pubdir) do
                                if file:match("^[%w%-]+%.json$") or file:match("^[%w%-]+%.json%.part$") then
                                    remove(self.pubdir .. "/" .. file)
                                end
                            end
                        end)
                        if not ok then
                            message(_("Could not clear cached lists. Check free space."))
                            return
                        end
                        self.bookmarks:reload()
                        if feed.mode == "downloads" then
                            return self:downloads(feed)
                        end
                        feed.cursor, feed.posts = nil, nil
                        feed.rows, feed.status, feed.empty, feed.hint =
                            {}, "", _("Feed cache cleared."), _("Tap refresh to fetch a new list.")
                        feed:refresh()
                    end,
                }))
            end),
            option(_("Close"), function() end),
        },
    })
    UIManager:show(dialog)
end

function Substack:forget(feed, row)
    if not row.cached then
        return
    end
    UIManager:show(Confirm:new({
        text = _(
            "Remove this offline copy? Your Substack account and KOReader annotations will stay unchanged."
        ),
        ok_text = _("Remove"),
        ok_callback = function()
            if not pcall(self.db.removePost, self.db, postid(row.post.post or row.post)) then
                message(_("Could not remove this download."))
                return
            end
            self.bookmarks:reload()
            row.cached, row.pending = false, false
            if feed.mode == "downloads" then
                self:downloads(feed, feed.offset)
            else
                feed:refresh()
            end
        end,
    }))
end

function Substack:download(row, p, id)
    if not self.api:hasSession() then
        return nil, requestError("session")
    end
    local full, err
    if p.note_id then
        local body = p.note:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"):gsub("\r?\n", "<br />")
        local html = { "<p>" .. body .. "</p>" }
        for _, url in ipairs(p.photos or {}) do
            if not url:find('["<>]') then
                html[#html + 1] = '<img src="' .. url:gsub("&", "&amp;") .. '" />'
            end
        end
        full = { title = p.title, body_html = table.concat(html), post_date = p.post_date }
    else
        full, err = self.api:getPostByUrl(p.canonical_url or p.url, p.id, row.subdomain, p.slug)
    end
    if not full then
        return nil, requestError(err)
    end
    local fp = full.post or full
    if
        fp.is_preview
        or fp.truncated_body_text == true
        or fp.has_access == false
        or fp.is_paywalled == true and fp.has_access ~= true
    then
        return nil, _("Only a preview is available for this account.")
    end
    local html = fp.body_html or ""
    if html == "" then
        return nil, requestError("content")
    end
    local pictures, total, attempts = {}, 0, 0
    html = html:gsub("<img%s[^>]*>", function(tag)
        if
            (not p.note_id and self.settings.show_images == false)
            or attempts >= 12
            or total >= 6 * 1024 * 1024
        then
            return ""
        end
        local url = tag:match('%ssrc%s*=%s*"([^"]+)"') or tag:match("%ssrc%s*=%s*'([^']+)'")
        if not url or not url:match("^https://") then
            return ""
        end
        url = util.htmlEntitiesToUtf8(url):gsub("f_auto", "f_jpg"):gsub("f_webp", "f_jpg")
        attempts = attempts + 1
        local ok, bytes = pcall(self.api.downloadData, self.api, url)
        if not ok or type(bytes) ~= "string" or total + #bytes > 6 * 1024 * 1024 then
            return ""
        end
        local ext = Native.imageType(bytes)
        if not ext then
            return ""
        end
        total = total + #bytes
        local hash = id:gsub("[^%w%-]", "") .. "_" .. (#pictures + 1)
        pictures[#pictures + 1] = { url_hash = hash, data = bytes, extension = ext }
        return '<img src="images/' .. hash .. "." .. ext .. '" />'
    end)
    if p.note_id and #pictures < #(p.photos or {}) then
        return nil, _("Could not download every photo. Please retry on Wi-Fi.")
    end
    if not Native.readable(html, pictures) then
        return nil, requestError("content")
    end
    local record = {
        id = id,
        title = fp.title or row.title,
        publication = row.publication,
        subdomain = row.subdomain or "",
        html_content = html,
        metadata = {
            post_date = fp.post_date or p.post_date,
            canonical_url = fp.canonical_url or p.canonical_url,
            publishedBylines = fp.publishedBylines,
            subtitle = fp.subtitle or p.subtitle,
            language = fp.language or p.language,
        },
    }
    return record, pictures
end

local function storeArticle(db, article, bookmarks, settings)
    local id = article.record.id
    local scope = bookmarks:target(id)
    local ok = pcall(db.savePost, db, article.record, article.pictures, scope)
    if ok and scope then
        if not pcall(bookmarks.reload, bookmarks) then
            message(_("Saved offline. Refresh Saved to retry sync."))
        elseif not settings.debug_offline and Network:isConnected() then
            bookmarks:send(id, bookmarkChanged)
        end
    end
    if not ok then
        message(_("Could not save. Check free space and try again."))
    end
    return ok
end

function Substack:saveReading()
    local current = session.current
    if not current or self.article ~= current.path then
        return
    end
    local bookmarks, id = current.bookmarks, current.record.id
    if current.saved then
        local scope = bookmarks:target(id)
        if scope then
            if not pcall(current.db.queueBookmark, current.db, scope, id) then
                return message(_("Could not queue bookmark."))
            end
            bookmarks:reload()
            if not current.settings.debug_offline and Network:isConnected() then
                bookmarks:send(id, bookmarkChanged)
            end
        end
    elseif not storeArticle(current.db, current, bookmarks, current.settings) then
        return
    end
    current.saved = true
    message(
        bookmarks.pending[id] and _("Saved offline. Substack sync pending.")
            or bookmarks.known[id] and _("Saved on Kindle and Substack.")
            or _("Saved on this Kindle.")
    )
end

function Substack:read(feed, row, article)
    local ok, path = pcall(Native.create, row.post, article.record, article.pictures)
    if not ok or not path then
        return message(_("Cannot create EPUB. Check storage."))
    end
    session.view, session.feed = snapshot(feed), nil
    article.path, article.db, article.saved = path, self.db, row.cached
    article.bookmarks, article.settings = self.bookmarks, self.settings
    session.current = article
    if G_reader_settings then
        session.haveBook, session.book = true, G_reader_settings:readSetting("lastfile")
        session.directory = G_reader_settings:readSetting("lastdir")
    end
    -- Close and launch in the same tick. No invisible modal or timeout
    -- remains over the reader if the engine fails, reloads or opens a dialog.
    self:cancelList(feed)
    feed.handoff = true
    UIManager:nextTick(function()
        if session.current ~= article then
            return
        end
        session.pendingOpen = article
        if not feed.closed then
            UIManager:close(feed)
        end
        trace("opening article")
        local ok = pcall(function()
            if self.ui.document and self.ui.switchDocument then
                self.ui:switchDocument(path, true)
            else
                require("apps/reader/readerui"):showReader(path, nil, true)
            end
        end)
        -- KOReader can decline an open without throwing. If the same
        -- manager is still live and uncovered after the reader's next tick,
        -- recover the previous view. Never dismiss a real prompt or book.
        local function recover()
            if session.pendingOpen ~= article then
                return
            end
            local owner = activePlugin() or self
            if owner.article or owner.closed then
                return
            end
            session.pendingOpen = nil
            trace("opening interrupted")
            session.current = nil
            restoreSettings()
            owner:onSubstackAppMain()
            message(_("Could not open this EPUB. Try again from the feed."))
        end
        if not ok then
            recover()
        elseif UIManager.tickAfterNext then
            UIManager:tickAfterNext(function()
                if session.pendingOpen ~= article then
                    return
                end
                local top = UIManager:getTopmostVisibleWidget()
                if top == self.ui then
                    recover()
                end
            end)
        end
    end)
end

function Substack:handleArticle(feed, row, save)
    if feed.closed or feed.opening or feed.handoff then
        return
    end
    local p = row.post.post or row.post
    local id = postid(p)
    if id == "" or session.saves[id] then
        return
    end
    if row.cached and save then
        return self:forget(feed, row)
    end
    local db, bookmarks, settings = self.db, self.bookmarks, self.settings
    local function complete(article, err)
        if save then
            session.saves[id] = nil
            row.saving = false
        else
            row.opening, feed.opening = false, nil
            if feed.closed then
                return
            end
        end
        if article and save then
            row.cached = storeArticle(db, article, bookmarks, settings)
            row.failed = not row.cached
        elseif article then
            return self:read(feed, row, article)
        else
            row.failed = save
            if not feed.closed then
                message(
                    type(err) == "string"
                            and err ~= "format"
                            and err ~= "connection"
                            and err ~= "worker"
                            and err
                        or requestError(err)
                )
            end
        end
        local active = session.feed
        if active and not active.closed then
            if active.owner.bookmarks ~= bookmarks then
                active.owner.bookmarks:reload()
            end
            if active.mode == "downloads" then
                active.owner:downloads(active, active.offset)
            else
                active.owner:syncSaved(active)
                if feed == active and save then
                    active:refreshRow(row)
                else
                    active:refresh()
                end
            end
        end
    end
    if row.cached then
        local ok, article = pcall(function()
            local record = assert(db:getPost(id))
            return { record = record, pictures = db:getImagesForPost(id) }
        end)
        if not ok then
            return message(_("Cannot read this saved article."))
        end
        return complete(article)
    end
    if p.demo then
        local record, pictures = Demo.read(p, id)
        return complete({ record = record, pictures = pictures })
    end
    if not self:online() then
        if row.cloud then
            return message(
                _("This article is on Substack. Connect to Wi-Fi and tap the down arrow to download it.")
            )
        end
        return message(_("Connect to Wi-Fi and check your sign-in."))
    end
    Media.cancel(feed)
    if feed.loading and not save then
        self:cancelList(feed)
    end
    local client = { api = self.api, settings = self.settings }
    local job = { priority = not save, row = row, done = complete }
    job.work = function()
        local record, pictures = Substack.download(client, row, p, id)
        if not record then
            return nil, pictures
        end
        return { record = record, pictures = pictures }
    end
    if save then
        session.saves[id], row.saving = job, true
    else
        feed.opening, row.opening = job, true
    end
    if save then
        feed:refreshRow(row)
    else
        feed:refresh()
    end
    Jobs.submit(job)
end

function Substack:action(feed, row, action)
    if feed.opening then
        return
    end
    Media.cancel(feed)
    if action == 1 then
        return Social.reaction(self, feed, row, message)
    end
    if action == 2 then
        return Social.comments(self, feed, row)
    end
    if action == 3 then
        return Social.restack(self, feed, row)
    end
    local url = Social.link(row.post)
    if url then
        self:qr(_("Share this link"), url)
    end
end

function Substack:photo(feed, row, index)
    local function show(n)
        Media.view(feed, row.photos[n], row.byline ~= "" and row.byline or row.publication, function()
            message(_("Image unavailable. Check Wi-Fi and try again."))
        end)
    end
    if #row.photos <= 2 then
        return show(index)
    end
    local dialog, buttons = nil, {}
    for i = 1, #row.photos do
        local r = math.ceil(i / 3)
        buttons[r] = buttons[r] or {}
        table.insert(buttons[r], {
            text = _("Photo") .. " " .. i,
            callback = function()
                UIManager:close(dialog)
                show(i)
            end,
        })
    end
    dialog = Dialog:new({ title = _("Photos"), modal = true, buttons = buttons })
    UIManager:show(dialog)
end

function Substack:openPost(feed, row)
    if row.note and not row.cached then
        UIManager:show(require("ui/widget/textviewer"):new({
            title = row.title,
            modal = true,
            text = row.note ~= "" and row.note or _("Photo Note"),
            add_default_buttons = true,
            buttons_table = {
                {
                    {
                        text = _("Save offline"),
                        callback = function()
                            self:handleArticle(feed, row, true)
                        end,
                    },
                    {
                        text = _("Share"),
                        callback = function()
                            self:action(feed, row, 4)
                        end,
                    },
                },
            },
        }))
        return
    end
    return self:handleArticle(feed, row, false)
end

return Substack
