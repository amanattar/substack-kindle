local Main = require("main")
local native = require("substackapp_native")
local Client = require("substackapp_client")
local Utils = require("substackapp_utils")
-- A separate statistics instance per book shares the global preference.
local globalStats = { is_enabled = true }
local statsPrototype = { settings = globalStats }
function statsPrototype:onReaderReady()
    if self.settings.is_enabled then
        self:initData()
    end
end
function statsPrototype:initData()
    self.tracking = true
end

local function open(path, noStatistics)
    local ui = {
        menu = { registerToMainMenu = function() end },
        document = path and { file = path },
        back = {},
        handleEvent = function(self, event)
            self.gesture_calls = (self.gesture_calls or 0) + 1
            return true
        end,
        view = { paintTo = function() end },
        registerTouchZones = function(self, zones)
            self.zone = zones[1]
        end,
        onClose = function()
            exited = true
        end,
        showFileManager = function(_, file)
            oldfile = file
        end,
        setLastDirForFileBrowser = function(_, p)
            lastdir = p
        end,
    }
    local plugin = Main:new({ ui = ui })
    if path then
        if not noStatistics then
            ui.statistics = setmetatable({ document = ui.document }, { __index = statsPrototype })
        end
        plugin:onDocSettingsLoad({}, ui.document)
        -- Statistics may receive ReaderReady before or after Substack.
        if ui.statistics then
            ui.statistics:onReaderReady()
        end
        plugin:onReaderReady()
    end
    return plugin
end
local function write(path, bytes)
    local f = assert(io.open(path, "wb"))
    assert(f:write(bytes or ""))
    f:close()
end
local function option(plugin, feed, name)
    assert(shown == feed and feed.owner == plugin)
    feed:paintTo(bb, 0, 0)
    local offset = math.floor(27 * S)
    feed:onFeedTap(nil, { pos = { x = W - offset, y = offset } })
    assert(shown ~= feed and shown.title == "Substack App", "Options must open above the feed")
    if
        name == "Post limit"
        or name == "Download images"
        or name == "Offline mode"
        or name == "Clear feed cache"
        or name == "Count reading time"
    then
        for _, row in ipairs(shown.buttons) do
            if row[1].text == "Settings" then
                row[1].callback()
                break
            end
        end
        assert(shown.title == "Settings")
    end
    for _, row in ipairs(shown.buttons) do
        if row[1].text:sub(1, #name) == name then
            row[1].callback()
            return
        end
    end
    error("Missing option " .. name)
end
local function confirm()
    local dialog = shown
    require("ui/uimanager"):close(dialog)
    dialog.ok_callback()
end
local function close(path)
    local reader = open(path)
    reader:onCloseDocument()
    reader:onCloseWidget()
    return reader
end
online = true
local fresh = open()
local menus = {}
fresh:addToMainMenu(menus)
assert(menus.substackapp.sorting_hint == "tools")
menus.substackapp.callback()
assert(fresh.feed and fresh.feed.status == "No session")
option(fresh, fresh.feed, "Close")
assert(shown == fresh.feed)
option(fresh, fresh.feed, "Post limit")
assert(shown.keyboard_open and shown.input == "20", "Post limit must open above the feed")
shown.buttons[1][1].callback()
assert(shown == fresh.feed)
print("PASS  Menu tap, close, reopen, post limit dialog and cancel")
fresh.feed:paintTo(bb, 0, 0)
-- Tap the welcome screen call to action without ever supplying a session.
local sampleButton = fresh.feed.hits[#fresh.feed.hits]
fresh.feed:onFeedTap(nil, { pos = { x = sampleButton.x + 10, y = sampleButton.y + 10 } })
assert(fresh.feed.mode == "demo" and #fresh.feed.rows == 100)
fresh.feed:paintTo(bb, 0, 0)
fresh.feed:onFeedTap(nil, { pos = { x = 210, y = 480 } })
assert(opened and attributes(opened) and #fresh.db:list() == 0 and calls == 0)
local sampleReader = open(opened)
assert(sampleReader.ui.statistics.tracking)
local history = require("readhistory")
history.last, history.touched = "ordinary.epub", false
history:addItem(opened)
history:updateLastBookTime()
assert(history.last == "ordinary.epub" and not history.touched)
sampleReader:releaseHistory()
history:addItem("another.epub")
history:updateLastBookTime()
assert(history.last == "another.epub" and history.touched)
local noStats = open(opened, true)
assert(noStats.ui.statistics == nil)
noStats:releaseHistory()
assert(open(root .. "/post-123.epub").ui.statistics.tracking)
assert(open(root .. "/substackapp_native/personal.epub").ui.statistics.tracking)
local back = close(opened)
back.ui:showFileManager(opened)
local demo = open()
assert(demo.feed and demo.feed.mode == "demo")
demo.feed:onFeedBack()
demo.feed:onFeedBack()
assert(shown == nil, "No hidden dialog should appear when leaving the feed")
assert(not attributes(opened))
print("PASS  First run, menu and offline sample without an account")

local client = Client:new("demo")
assert(not Client:new("bad\nheader").sid and not Client:new("key=x; other=y").sid)
assert(Client:new("substack.sid=demo==").sid == "demo==")
assert(not Client:new():request("/reader/posts"))
assert(not client:fetch("http://substack.com/api/v1/posts", true))
assert(not client:fetch("https://substack.com.example.org/api/v1/posts", true))
assert(not client:fetch("https://pictures.example.org/file", false))
names = { "example.org" }
assert(not client:request("/reader/posts") and calls == 0)
names = nil
respond = function(url, cookie)
    if url:find("/reader/") then
        assert(cookie == "substack.sid=demo")
    else
        assert(not cookie)
    end
    return 302, "", "https://other.example.org/redirect"
end
assert(not client:request("/reader/posts") and calls == 1)
assert(not client:fetch("https://substack.com/api/v1/image", false) and calls == 2)
respond = function(url, cookie)
    assert(not cookie)
    if url:find("next") then
        return 200, png
    end
    return 302, "", "/next"
end
assert(client:fetch("https://images.substackcdn.com/pic", false) == png)
respond = function()
    return 200, string.rep("x", 2097153)
end
assert(not client:fetch("https://images.substackcdn.com/large", false))
assert(require("ssl.https").TIMEOUT == 60)
print("PASS  Missing session, certificate hostname, destinations, redirects and size limits")

local publication = { id = 1, name = "Field notes", subdomain = "fieldnotes" }
local post =
    { id = 123, title = "A walk & a book", publication_id = 1, slug = "walking", post_date = "2026-08-27" }
post.body_html = "This should never reach the list cache"
local posts = { post }
for i = 1, 24 do
    posts[i + 1] = { post = { id = i, title = "Letter " .. i, publication_id = 1, post_date = "2026-07-01" } }
end
respond = function(url, cookie)
    if url:find("images.substackcdn.com", 1, true) then
        assert(not cookie)
        return 200, png
    end
    assert(cookie == "substack.sid=demo")
    if url:find("/reader/feed", 1, true) then
        local start = url:find("cursor=second%%2B%%2F%%3D") and 21 or url:find("cursor=third") and 41 or 1
        local items = {
            { type = "note", comment = { body = "do not cache this" } },
            { type = "post", post = { id = 991, type = "podcast", title = "Audio only" } },
            { type = "post", publication = publication, post = post },
        }
        for i = start, start + 19 do
            items[#items + 1] = {
                post = { id = i, title = "Story " .. i, post_date = "2026-10-01" },
                publication = publication,
            }
        end
        return 200, encode_json({ items = items, nextCursor = start == 1 and "second+/=" or "third" })
    end
    if url:find("/subscriptions") then
        return 200, encode_json({ publications = { publication, publication } })
    end
    if url:find("inboxType=saved") then
        return 200, encode_json({ posts = { post } })
    end
    if url:find("/posts?limit", 1, true) then
        return 200, encode_json({ posts = posts, publications = { publication } })
    end
    return 200,
        encode_json({
            post = {
                title = "A walk & a book",
                body_html = [[
        <h2>Notes &amp; maps</h2><p>The <b>first</b> pages<span> & more</p>
        <img src="https://images.substackcdn.com/pic" />
        <script>forbidden</script><a href="javascript:forbidden()">plain text</a>]],
            },
        })
end
write(root .. "/substack_cookie.txt", "demo\n")
write(root .. "/substackapp_settings.json", '{"cookie":"obsolete"}')
local f = open()
f:onSubstackAppOpen()
local feed = f.feed
assert(feed.mode == "home" and #feed.rows == 21 and feed.rows[1].post.id == 123)
assert(f:buildRows("home", nil, { posts = { { id = 124 } } })[1].title == "Untitled")
assert(not Utils.readJSON(f.cache.home).posts[1].body_html)
feed:paintTo(bb, 0, 0)
for i = 1, 30 do
    feed:onFeedSwipe(nil, { direction = "north" })
    feed:paintTo(bb, 0, 0)
end
assert(#feed.rows == 61 and not feed.cursor and feed.rows[61].title == "Story 60")
print("PASS  Ranked Home, 61 articles, duplicate and media filtering, encoded and repeated cursors")
option(f, feed, "Inbox")
assert(not Utils.readJSON(root .. "/substackapp_settings.json").cookie)
assert(feed and #feed.rows == 20 and feed.mode == "inbox" and feed.rows[1].publication == "Field notes")
feed:paintTo(bb, 0, 0)
assert(feed.offset == 0 and feed.viewport.h > 0)
assert(not Utils.readJSON(f.cache.inbox).posts[1].body_html)
local success = respond
respond = function()
    return 401, ""
end
f:loadFeed(feed, "inbox", nil, true)
assert(#feed.rows == 20 and #Utils.readJSON(f.cache.inbox).posts == 25)
respond = success
assert(shown.timeout)
require("ui/uimanager"):close(shown)
feed:paintTo(bb, 0, 0)
print("PASS  Feed data minimization and fallback on expired session")
local y0 = feed.viewport.y
feed:onFeedPan(nil, { relative = { x = 0, y = -74 }, start_pos = { y = 900 }, pos = { y = 826 } })
feed:paintTo(bb, 0, 0)
assert(feed.offset > 0 and feed.offset < 1)
feed:onFeedRelease(nil, { pos = { y = 815 } })
feed:paintTo(bb, 0, 0)
assert(math.abs(feed.offset * feed:tile(1).h - 85) < 1)
feed:onFeedPan(nil, { relative = { x = 0, y = -80 }, start_pos = { y = 800 }, pos = { y = 720 } })
feed:onFeedSwipe(nil, { direction = "north", distance = 100 })
feed:paintTo(bb, 0, 0)
assert(math.abs(feed.offset * feed:tile(1).h - 217) < 1)
assert(feed.viewport.y == y0)
feed:onFeedSwipe(nil, { direction = "south", distance = 450 })
feed:paintTo(bb, 0, 0)
assert(feed.offset == 0)
print("PASS  Continuous drag, release, flick distance, fixed navigation and top boundary")
option(f, feed, "Substack bookmarks")
assert(feed.mode == "downloads" and #feed.rows == 1)
option(f, feed, "Following")
assert(feed.mode == "following" and #feed.rows == 1 and feed.rows[1].pub)
feed:paintTo(bb, 0, 0)
feed:onFeedTap(nil, { pos = { x = 1130, y = feed.viewport.y + 60 } })
assert(feed.rows[1].fav)
feed:onFeedTap(nil, { pos = { x = 200, y = feed.viewport.y + 60 } })
assert(feed.pub.name == "Field notes")
feed:onFeedBack()
assert(not feed.pub and feed.mode == "following")
for _, dims in ipairs({
    { 1236, 1648, 2.75 },
    { 1648, 1236, 2.75 },
    { 1236, 1648, 3.3 },
    { 600, 800, 1.4 },
    {
        1236,
        1648,
        2.1,
    },
}) do
    W, H, S = unpack(dims)
    feed:onSetDimensions({ w = W, h = H })
    option(f, feed, "Close")
    assert(shown == feed)
    f:loadFeed(feed, "inbox")
    for swipe = 1, 10 do
        feed:paintTo(bb, 0, 0)
        feed:onFeedSwipe(nil, { direction = "north" })
    end
    f:loadFeed(feed, "saved")
    feed:paintTo(bb, 0, 0)
end
print("PASS  Inbox, Saved, Following, stars, publication pages, scrolling, taps and rotation")
assert(f.settings.show_images ~= false)
option(f, feed, "Download images")
assert(f.settings.show_images == false)
option(f, feed, "Download images")
assert(f.settings.show_images == true)
feed:paintTo(bb, 0, 0)
feed:onFeedTap(nil, { pos = { x = W - 48, y = feed.viewport.y + 42 } })
assert(#f.db:list() == 1 and feed.rows[1].cached)
feed:onFeedTap(nil, { pos = { x = 100, y = feed.viewport.y + feed:tile(1).header + 20 } })
local dir = root .. "/substackapp_native/"
assert(opened == dir .. "post-123.epub" and attributes(opened) and not f.feed)
assert(#f.db:list() == 1 and f.db:getImagesForPost("123")[1].data == png)
removed = nil
local reader = open(opened)
assert(reader.ui.statistics.tracking and globalStats.is_enabled)
reader:onPreserveCurrentSession()
reader:onCloseDocument()
reader:onCloseWidget()
assert(attributes(opened) and not removed)
reader = close(opened)
assert(reader.ui.statistics.tracking)
assert(removed == opened and not attributes(opened))
reader.ui:showFileManager(opened)
assert(lastdir == "/books" and oldfile == nil)
local other = root .. "/post-123.epub"
write(other)
close(other)
assert(attributes(other))
write(opened)
write(opened .. ".part")
mkdir(dir .. "post-123.sdr")
write(dir .. "personal.epub")
native.sweep(opened)
assert(attributes(opened))
native.sweep(nil)
assert(not attributes(opened) and not attributes(opened .. ".part"))
assert(attributes(dir .. "post-123.sdr") and attributes(dir .. "personal.epub"))
print("PASS  Reload, normal close, last directory, sidecars and unrelated books")

local before = calls
online = false
f = open()
feed = assert(f.feed)
feed:paintTo(bb, 0, 0)
feed:onFeedTap(nil, { pos = { x = W - 80, y = H - 45 } })
assert(feed.mode == "downloads")
assert(#feed.rows == 1 and feed.rows[1].cached)
feed:paintTo(bb, 0, 0)
local path = assert(native.create(feed.rows[1].post, f.db:getPost("123"), f.db:getImagesForPost("123")))
assert(path == opened and calls == before)
local included = open(path)
assert(included.ui.statistics.tracking)
included:releaseHistory()
option(f, feed, "Count reading time")
assert(Utils.readJSON(f.settings_file).count_reading_time == false)
local excluded = open(path)
excluded.ui.statistics:initData()
assert(not excluded.ui.statistics.tracking)
excluded:releaseHistory()
assert(open(other).ui.statistics.tracking)
option(f, feed, "Count reading time")
globalStats.is_enabled = false
local disabled = open(path)
assert(not disabled.ui.statistics.tracking and not globalStats.is_enabled)
disabled:releaseHistory()
globalStats.is_enabled = true
assert(calls == before)
print("PASS  Reading time by default, local opt-out and global privacy controls")
close(path)
feed:onFeedHold(nil, { pos = { x = 100, y = 350 } })
confirm()
assert(
    #feed.rows == 1
        and feed.rows[1].cloud
        and not feed.rows[1].cached
        and #f.db:list() == 0
        and #f.db:getImagesForPost("123") == 0
)
option(f, feed, "Download images")
assert(not f.settings.show_images)
online = true
f:loadFeed(feed, "home")
feed:paintTo(bb, 0, 0)
feed:onFeedSwipe(nil, { direction = "north" })
feed:paintTo(bb, 0, 0)
before = calls
local savedOffset = feed.offset
local target = feed.rows[4]
f:openPost(feed, target)
assert(calls == before + 1 and #f.db:list() == 0)
local reading = open(opened)
local articleMenu = {}
reading:addToMainMenu(articleMenu)
online = false
articleMenu.substackapp.sub_item_table[2].callback()
assert(#f.db:list() == 1 and calls == before + 1)
require("ui/uimanager"):close(shown)
reading.ui.onClose = function()
    reading:onCloseDocument()
    reading:onCloseWidget()
end
assert(reading.ui.zone.id == "substackapp_close" and reading.ui.zone.ges == "tap")
local screen = require("device").screen
screen.bb = bb
local painted
bb.paintCircle = function(_, cx, cy, r)
    painted = cx >= r and cy >= r
end
reading.ui.view:paintTo(bb, 0, 0)
assert(painted)
screen.bb = nil
assert(reading.ui.zone.handler())
assert(reading.ui.back:onBack()) -- duplicate Back during teardown is harmless
f = open()
feed = assert(f.feed)
assert(feed.offset == savedOffset and feed.rows[4].cached and not attributes(opened))
print("PASS  Temporary read, in-reader offline save, one Back to original Home page")
option(f, feed, "Offline mode")
before = calls
f:loadFeed(feed, "inbox", nil, true)
assert(calls == before and #feed.rows == 20)
if shown.timeout then
    require("ui/uimanager"):close(shown)
end
option(f, feed, "Clear feed cache")
confirm()
assert(#f.db:list() == 1 and not attributes(f.cache.inbox) and not attributes(f.cache.home))
assert(attributes(dir .. "post-123.sdr") and attributes(root .. "/substack_cookie.txt"))
f:loadFeed(feed, "downloads")
f:openPost(feed, feed.rows[1])
assert(attributes(opened) and calls == before)
close(opened)
f.db:removePost(tostring(target.post.id))
local legacy = native.create({ id = 999 }, {
    title = "Older post",
    html_content = "<body><div class='header-title'>forbidden</div><hr/><p>Old article</p></body>",
}, {})
close(legacy)
print("PASS  Offline reading, selective removal, explicit retention, feed cache clear and v1.0.3 HTML")

-- A fresh KOReader session waits for explicit plugin invocation.
os.remove(root .. "/substack_cookie.txt")
local settings = { lastdir = "/novels", lastfile = "/novels/ordinary.epub" }
G_reader_settings = {
    readSetting = function(_, key)
        return settings[key]
    end,
    saveSetting = function(_, key, value)
        settings[key] = value
    end,
}
package.loaded.main = nil
Main = require("main")
local launched = open()
assert(not launched.feed)
launched:onSubstackAppOpen()
assert(launched.feed.mode == "home" and settings.lastdir == "/novels")
launched:setup()
shown.buttons[1][1].callback()
assert(shown.modal and shown.text == "https://github.com/amanattar/koreader-substack#4-connect-substack")
shown:paintTo(bb, 0, 0)
shown:onDismissCode()
launched:publication(launched.feed, publication)
shown.buttons[2][1].callback()
assert(shown.text == "https://fieldnotes.substack.com/subscribe")
require("ui/uimanager"):close(shown)
option(launched, launched.feed, "Demo feed")
local demoFeed = launched.feed
demoFeed:paintTo(bb, 0, 0)
demoFeed:onFeedSwipe(nil, { direction = "north", distance = 530 })
local demoOffset = demoFeed.offset
demoFeed:paintTo(bb, 0, 0)
local item = demoFeed.rows[math.floor(demoOffset) + 1]
launched:handleArticle(demoFeed, item, true)
assert(item.cached and #launched.db:list() == 1)
launched:openPost(demoFeed, item)
settings.lastfile = opened
local r = close(opened)
r.ui:showFileManager(opened)
launched = open()
assert(launched.feed.mode == "demo" and settings.lastfile == "/novels/ordinary.epub")
launched.feed:paintTo(bb, 0, 0)
assert(demoOffset > 0 and launched.feed.offset == demoOffset)
launched:loadFeed(launched.feed, "downloads")
launched:openPost(launched.feed, launched.feed.rows[1])
assert(calls == before)
local offline = close(opened)
offline.ui:showFileManager(opened)
launched = open()
launched:forget(launched.feed, launched.feed.rows[1])
confirm()
launched.feed:onFeedBack()
assert(not exited and settings.lastdir == "/novels")
print(
    "PASS  Plugin-only startup, QR destinations, demo saves, offline reopen, original KOReader preferences and exit"
)

local home = require("substackapp_home")
local fake = { n = 0 }
function fake:getHome(cursor)
    self.n = self.n + 1
    return { items = { { type = "note" } }, nextCursor = "sparse-" .. self.n }
end
local sparse = home.fetch(fake)
assert(fake.n == 3 and sparse.cursor == "sparse-3" and #sparse.posts == 0)
function fake:getHome(cursor)
    return { items = { { comment = { attachments = { { post = post } } } } }, nextCursor = cursor }
end
local linked = home.fetch(fake, sparse.cursor)
assert(#linked.posts == 1 and not linked.cursor and linked.posts[1].id == 123)
assert(not native.readable("<iframe>embed</iframe>", {}))
assert(not native.readable("<script>private</script>", {}))
print("PASS  Bounded sparse pages, linked articles, empty body rejection")

-- A late reply must never open a book after the user has moved away.
write(root .. "/substack_cookie.txt", "demo")
write(root .. "/substackapp_settings.json", "{}")
online = true
local jobs = require("substackapp_jobs")
local submit, current = jobs.submit, nil
jobs.submit = function(job)
    current = job
end
local app = open()
app:onSubstackAppOpen()
feed = app.feed
assert(current and feed.loading == current)
local first = current
local data = first.work()
first.done(data)
local original = opened
local firstRow = feed.rows[1]
app:openPost(feed, firstRow)
local pending = current
assert(feed.opening == pending)
feed:onFeedBack()
assert(pending.cancelled and not feed.opening)
-- Jobs suppresses the callback even if the worker had already produced output.
assert(opened == original and not attributes(original))
local count = calls
app:handleArticle(feed, firstRow, true)
local save = current
app:handleArticle(feed, firstRow, true)
assert(current == save and firstRow.saving and calls == count)
app:loadFeed(feed, "downloads")
save.done(save.work())
assert(#feed.rows == 1 and feed.rows[1].cached)
app:forget(feed, feed.rows[1])
confirm()
assert(#app.db:list() == 0)
jobs.submit = submit
respond = function()
    return 200, encode_json({ post = { id = 123, body_html = "<p>Preview</p>", is_preview = true } })
end
app:loadFeed(feed, "home")
app:handleArticle(feed, feed.rows[1], true)
assert(feed.rows[1].failed and not feed.rows[1].cached and #app.db:list() == 0)
print("PASS  Back cancels opening, duplicate save, save across tabs and restricted preview")

-- Coexistence with the original plugin. A sweep must leave its EPUBs alone.
mkdir(root .. "/substack_native")
local originalBook = root .. "/substack_native/post-123.epub"
write(originalBook, "old plugin book")
assert(not native.owns(originalBook))
native.sweep(nil)
assert(attributes(originalBook))
assert(app.settings_file == root .. "/substackapp_settings.json")
assert(app.db.path == root .. "/substackapp_cache.sqlite3")
for _, file in pairs(app.cache) do
    assert(file:find("/substackapp_", 1, true))
end
local menu = { substack = { text = "Substack Reader" } }
app:addToMainMenu(menu)
assert(menu.substack.text == "Substack Reader" and menu.substackapp.text == "Substack App")
print("PASS  Separate app menus, local storage and EPUB cleanup")

local book = open(root .. "/plain.epub")
local timer = book.ui.statistics
function timer:onReadingPaused()
    self._reading_paused_ts = 123
end
function timer:onReadingResumed()
    self._reading_paused_ts = nil
end
online = false
book:onSubstackAppOpen()
assert(timer._reading_paused_ts == 123)
book.feed:onFeedBack()
assert(timer._reading_paused_ts == nil)
timer._reading_paused_ts = 99
book:onSubstackAppOpen()
book.feed:onFeedBack()
assert(timer._reading_paused_ts == 99)
print("PASS  Browsing pauses the underlying book and preserves an existing pause")

-- A post and a Note may have the same numeric ID. No writes are made to
-- the network. Test through the actual touch targets and HTTP client.
online = true
local media = require("substackapp_media")
local src = "https://substack-post-media.s3.amazonaws.com/public/images/example.jpg"
local image = { type = "image", imageWidth = 480, imageHeight = 320, imageUrl = src }
local c = {
    id = 123,
    name = "An author",
    handle = "author",
    body = "One < two & three\nदूसरी पंक्ति",
    attachments = { image, { type = "image", imageUrl = src, explicit = true } },
    reaction_count = 8,
    descendants_count = 1,
    user_primary_publication = publication,
    type = "feed",
}
local mixed = {
    items = {
        { type = "comment", comment = c },
        { type = "post", post = post, publication = publication },
        { type = "comment", comment = c },
    },
}
local sent, refuse = {}, false
respond = function(url, cookie, method)
    if url:find("substackcdn.com", 1, true) then
        assert(not cookie)
        return 200, png
    end
    assert(cookie == "substack.sid=demo")
    if method ~= "GET" then
        sent[#sent + 1] = method .. " " .. url
        if refuse then
            return 403, ""
        end
        return 200, "{}"
    end
    if url:find("/replies") then
        return 200,
            encode_json({ commentBranches = { { comment = { name = "A reader", body = "A reply" } } } })
    end
    return 200, encode_json(mixed)
end
local ui = require("ui/uimanager")
local api = {
    getHome = function()
        return mixed
    end,
}
assert(#home.fetch(api, nil, nil, true).posts == 1)
local social = open()
social:onSubstackAppOpen()
feed = social.feed
social:loadFeed(feed, "home", nil, true)
assert(#feed.rows == 2 and #sent == 0)
local note = feed.rows[1]
assert(note.post.note_id == "123" and #note.photos == 1 and note.note == c.body)
assert(note.post.id == "note_123" and feed.rows[2].post.id == 123)
assert(not media.url("https://other.example.org/image", 900))
assert(not social.api.client:heart("1/../../x", true, true))
W, H, S = 600, 1100, 1.4
feed:onSetDimensions({ w = W, h = H })
feed:paintTo(bb, 0, 0)
social:findInFeed(feed)
shown.input = "दूसरी"
shown.buttons[1][2].callback()
assert(feed.offset == 0 and shown == feed)
local card = feed:tile(1)
local function tap(x, y)
    feed:onFeedTap(nil, { pos = { x = x, y = feed.viewport.y + y } })
end
tap(42, card.bar + 24)
assert(sent[1] == "POST https://substack.com/api/v1/comment/123/reaction")
assert(note.post.liked and note.post.likes == 9 and Utils.readJSON(social.cache.home).posts[1].liked)
tap(42, card.bar + 24)
assert(sent[2]:match("^DELETE") and not note.post.liked and note.post.likes == 8)
refuse = true
social:action(feed, feed.rows[2], 1)
assert(sent[3] == "POST https://substack.com/api/v1/post/123/reaction" and not feed.rows[2].post.liked)
ui:close(shown)
tap(180, card.bar + 24)
assert(shown.title == "Replies" and shown.text:find("A reply", 1, true))
ui:close(shown)
tap(330, card.bar + 24)
assert(shown.ok_text == "Restack" and #sent == 3)
ui:close(shown)
tap(470, card.bar + 24)
assert(shown.text == "https://substack.com/@author/note/c-123")
ui:close(shown)
tap(180, card.header + 10)
assert(shown.text == c.body)
ui:close(shown)
local timers = {}
ui.scheduleIn = function(_, _, fn)
    timers[#timers + 1] = fn
end
ui.unschedule = function()
    timers = {}
end
feed:paintTo(bb, 0, 0)
while #timers > 0 do
    table.remove(timers, 1)()
end
assert(social.db:preview(note.photos[1]) == png)
ui.scheduleIn = nil
local draws = 0
local mock = {}
function mock:getWidth()
    return 480
end
function mock:getHeight()
    return 320
end
function mock:free() end
package.loaded["ui/renderimage"] = {
    renderImageData = function(_, bytes)
        assert(bytes == png)
        return mock
    end,
    scaleBlitBuffer = function()
        draws = draws + 1
        return mock
    end,
}
local canvas = bb.new(600, 800, 1)
function canvas:blitFrom(_, x, y, _, _, w, h)
    self:paintRect(x, y, w, h)
end
assert(media.paint(canvas, note.photos[1], false, 10, 10, 480, 320) and draws == 1)
tap(70, card.photoY + 30)
assert(shown.image == mock)
ui:close(shown)
do
    local original, offset = note.photos, feed.offset
    local photos = { original[1] }
    for n = 2, 7 do
        photos[n] = "https://substackcdn.com/" .. n .. ".png"
    end
    note.photos = photos
    note.revision = (note.revision or 0) + 1
    feed:paintTo(bb, 0, 0)
    local y = feed:tile(1).photoY + 30
    local jobs = require("substackapp_jobs")
    local submit = jobs.submit
    local queue = {}
    jobs.submit = function(job)
        queue[#queue + 1] = job
    end
    tap(70, y)
    local gallery = assert(feed.gallery)
    assert(shown == gallery and gallery.image == mock and gallery.percent == 0)
    local function swipe(direction, index)
        assert(gallery:onSwipe(nil, { direction = direction }))
        assert(shown == gallery and gallery._images_list_cur == index)
        assert(gallery.title_text:find(index .. " / 7", 1, true) == 1)
    end
    swipe("east", 1)
    assert(#queue == 1 and queue[1].key == photos[2])
    swipe("west", 2)
    assert(#queue == 1 and gallery.waiting == photos[2])
    local loading = gallery.image
    swipe("west", 3)
    assert(queue[1].cancelled and loading.freed)
    queue[1].done(png)
    assert(gallery.waiting == photos[3] and gallery.image ~= mock)
    queue[2].done(nil)
    assert(not gallery.waiting and gallery.image ~= mock)
    for n = 4, 7 do
        swipe("west", n)
        assert(#queue == n - 1 and queue[n - 1].key == photos[n])
        queue[n - 1].done(png)
        assert(gallery.image == mock and not gallery.waiting and social.db:preview(photos[n]) == png)
    end
    swipe("west", 7)
    gallery.scale_factor = 2
    swipe("east", 7)
    assert(gallery.panned == "east")
    gallery:onShowPrevImage()
    assert(gallery._images_list_cur == 6 and gallery.scale_factor == 0)
    swipe("east", 5)
    swipe("east", 4)
    swipe("east", 3)
    local late = gallery.job
    ui:close(gallery)
    assert(late.cancelled and not feed.gallery and feed.offset == offset)
    late.done(png)
    assert(shown == feed and not social.db:preview(photos[3]))
    jobs.submit = submit
    online = false
    tap(W - 70, y)
    gallery = assert(feed.gallery)
    assert(gallery._images_list_cur == 2 and gallery.percent == 1 / 6 and not gallery.waiting)
    swipe("east", 1)
    assert(gallery.image == mock)
    swipe("west", 2)
    swipe("west", 3)
    swipe("west", 4)
    assert(gallery.image == mock)
    social:onSuspend()
    assert(not feed.gallery and shown == feed and feed.offset == offset)
    online = true
    note.photos = original
    note.revision = note.revision + 1
    print(
        "PASS  Seven-photo gallery, direct thumbnail entry, swipe bounds, zoom, prefetch, failure, stale results, offline and suspend"
    )
end
social:handleArticle(feed, note, true)
assert(note.cached and social.db:getPost("note_123") and #social.db:getImagesForPost("note_123") == 1)
online = false
local savedNote =
    assert(native.create(note.post, social.db:getPost("note_123"), social.db:getImagesForPost("note_123")))
assert(attributes(savedNote))
native.sweep(nil)
social.db:removePost("note_123")
media.clear(social.db)
assert(not social.db:preview(note.photos[1]))
assert(#sent == 3)
online, refuse = true, false
social:action(feed, note, 3)
confirm()
assert(sent[4] == "POST https://substack.com/api/v1/restack" and note.post.restacked)
ui:close(shown)
local actions = require("substackapp_social")
actions.compose(social, feed, note)
shown.input = "test reply"
shown.buttons[1][2].callback()
assert(#sent == 4 and shown.ok_text == "Reply")
confirm()
assert(sent[5] == "POST https://substack.com/api/v1/comment/feed")
ui:close(shown)
assert(not social.api.client:publish("test", 123, false, "x.attacker.invalid"))
print("PASS  Confirmation and simulated public reply and restack")
print("PASS  Mixed feed, offline Note EPUB, photos, cached preview, replies, QR and simulated like/unlike")

-- Start a clean refresh from a scrolled, paginated Home. A repeated first
-- batch must not hide new items, or lose position during a network failure.
local latest = open()
local homeFeed
local refreshState = "first"
respond = function(url)
    if url:find("/subscriptions/page_v2", 1, true) then
        return 200,
            encode_json({ subscriptions = { { publication_id = 1 } }, publications = { publication } })
    end
    assert(url:find("/reader/feed?", 1, true))
    if refreshState == "error" then
        return 503, ""
    end
    if url:find("cursor=more", 1, true) then
        return 200, encode_json({ items = { { post = { id = 787, title = "A new card" } } } })
    end
    local list = {}
    for i = 1, 7 do
        list[i] = { post = { id = 300 + i, title = "Previously seen " .. i } }
    end
    return 200, encode_json({ items = list, nextCursor = "more" })
end
latest:onSubstackAppOpen()
homeFeed = latest.feed
latest:loadFeed(homeFeed, "home", nil, true)
homeFeed.offset = 2.25
homeFeed:paintTo(bb, 0, 0)
local function tapRefresh()
    homeFeed:onFeedTap(nil, { pos = { x = W - 96 * S, y = 25 * S } })
end
local previous = homeFeed.rows
refreshState = "error"
tapRefresh()
assert(homeFeed.rows == previous and homeFeed.offset == 2.25)
ui:close(shown)
refreshState = "ok"
tapRefresh()
assert(homeFeed.offset == 0 and #homeFeed.rows == 1 and homeFeed.rows[1].post.id == 787)
assert(Utils.readJSON(latest.cache.home).posts[1].id == 787)
homeFeed:paintTo(bb, 0, 0)
homeFeed:onFeedTap(nil, { pos = { x = W * 0.625, y = H - 32 } })
assert(homeFeed.mode == "following" and homeFeed.rows[1].pub.id == 1)
assert(not Utils.readJSON(latest.cache.following).subscriptions)
assert(not open(root .. "/novel.epub").ui.zone)
print(
    "PASS  Refresh button, failed refresh preserves scroll, new posts skip repeats, Following, ordinary book controls"
)

-- Reproduce a saved demo EPUB, ZenOS taking the top layer, and the launcher
-- retaining an old instance. Run queued events instead of synchronous stubs.
do
    local manager = { instance = latest.ui }
    -- Remove stale test overlays from previous scenarios before simulating a
    -- fresh FileManager session.
    ui:close(latest.feed)
    while shown do
        ui:close(shown)
    end
    latest:onSubstackAppOpen()
    package.loaded["apps/filemanager/filemanager"] = manager
    local readerUI = require("apps/reader/readerui")
    local demoData = require("substackapp_demo")
    local tasks = {}
    local immediate = ui.nextTick
    function ui:nextTick(fn)
        tasks[#tasks + 1] = fn
    end
    function ui:tickAfterNext(fn)
        self:nextTick(function()
            self:nextTick(fn)
        end)
    end
    local function drain()
        for i = 1, 50 do
            if #tasks == 0 then
                return
            end
            table.remove(tasks, 1)()
        end
        error("Unexpected callback loop")
    end
    latest.ui.substackapp = latest
    online = false
    for i = 1, 8 do
        local post = demoData.list().posts[i]
        local record, pictures = demoData.read(post, native.key(post))
        latest.db:savePost(record, pictures)
    end
    latest:loadFeed(latest.feed, "downloads")
    local owner = latest
    local zen = { modal = true }
    local function gesture(x, y)
        return { handler = "onGesture", args = { { ges = "tap", pos = { x = x, y = y } } } }
    end
    local netBefore = calls
    for i = 1, 12 do
        local origin = owner.feed
        origin.offset = 1.25
        origin:paintTo(bb, 0, 0)
        local offset = origin.offset
        local row = origin.rows[3]
        local key = row.post.id
        owner:openPost(origin, row)
        owner:openPost(origin, row)
        assert(#tasks == 1 and origin.handoff)
        drain()
        assert(origin.closed and opened:find(key, 1, true))
        owner:onCloseWidget()
        manager.instance = nil
        local reader = open(opened)
        readerUI.instance = reader.ui
        reader.ui.substackapp = reader
        local closeCount = 0
        reader.ui.onClose = function()
            closeCount = closeCount + 1
            reader:onCloseDocument()
            reader:onCloseWidget()
            readerUI.instance = nil
            reader.ui.document = nil
        end
        reader.ui.showFileManager = (function(wrapped)
            return function(self, file)
                wrapped(self, file)
                owner = open()
                manager.instance = owner.ui
                owner.ui.substackapp = owner
                ui:nextTick(function()
                    ui:show(zen)
                end)
            end
        end)(reader.ui.showFileManager)
        assert(reader.ui:handleEvent(gesture(350, 400)) and reader.ui.gesture_calls == 1)
        if i % 3 == 1 then
            reader.ui:handleEvent(gesture(18, 18))
            reader.ui:handleEvent(gesture(18, 18))
            assert(reader.ui.gesture_calls == 1)
        elseif i % 3 == 2 then
            reader.ui.back:onBack()
        else
            latest:onSubstackAppOpen()
        end
        assert(closeCount == 0)
        drain()
        assert(closeCount == 1 and not attributes(opened))
        assert(shown == owner.feed and owner.feed.mode == "downloads" and owner.feed.offset == offset)
        assert(owner.feed.rows[3].post.id == key)
        ui:close(zen)
        local previous = owner.feed
        ui:show(zen)
        latest:onSubstackAppOpen()
        assert(
            previous.closed and shown == owner.feed and shown.mode == "downloads" and shown.offset == offset
        )
        ui:close(zen)
    end
    assert(calls == netBefore)
    local realShow = readerUI.showReader
    readerUI.showReader = function()
        error("simulated failure")
    end
    local origin = owner.feed
    owner:openPost(origin, origin.rows[3])
    drain()
    assert(origin.closed and owner.feed and owner.feed.mode == "downloads" and shown.timeout)
    ui:close(shown)
    local active = owner.feed
    -- Only ZenOS Home and this feed are present in the no-op case.
    while shown and shown ~= active do
        ui:close(shown)
    end
    ui:show(owner.ui)
    readerUI.showReader = function() end
    owner:openPost(active, active.rows[3])
    drain()
    assert(active.closed and shown.timeout and owner.feed.mode == "downloads")
    ui:close(shown)
    assert(shown == owner.feed)
    readerUI.showReader = realShow
    ui.nextTick, ui.tickAfterNext = immediate, nil
    for _, item in ipairs(owner.db:list()) do
        owner.db:removePost(item.id)
    end
    owner:exit(owner.feed)
    package.loaded["apps/filemanager/filemanager"] = nil
    print(
        "PASS  12 offline Saved cycles, intercept corner before page flip, Back, stale shortcut, delayed ZenOS, repeated taps, failed/no-op opens"
    )
end

-- Saved combines account metadata with actual downloads. Exercise the HTTP
-- boundary, including an ambiguous POST that Substack may have already applied.
do
    local puts, reads, failed, server, accepted = 0, 0, false, {}, true
    online = true
    write(root .. "/substack_cookie.txt", "alice")
    write(root .. "/substackapp_settings.json", "{}")
    local function item(id)
        return { id = id, title = "Article " .. id, publication_id = 19, body_html = "<p>Test body</p>" }
    end
    respond = function(url, cookie, method)
        if method == "POST" then
            assert(cookie == "substack.sid=alice" and url == "https://substack.com/api/v1/posts/saved")
            puts = puts + 1
            if accepted then
                server[lastBookmark] = true
            end
            return failed and 503 or 200, "{}"
        end
        if url:find("inboxType=saved", 1, true) then
            reads = reads + 1
            assert(url:find("limit=20", 1, true))
            if url:find("cursor=", 1, true) then
                assert(url:find("cursor=a%2Bb%2F%3D", 1, true))
                if failed then
                    return 503, "{}"
                end
                local posts = { item(2002), item(2003) }
                for id in pairs(server) do
                    posts[#posts + 1] = item(id)
                end
                return 200, encode_json({ posts = posts })
            end
            return 200,
                encode_json({
                    posts = { item(2001), item(2002) },
                    publications = { { id = 19, name = "Letters" } },
                    more = true,
                    cursor = "a+b/=",
                    savedPosts = { { post_id = 2001, user_id = 123, created_at = "2026-12-29" } },
                })
        end
        local id = tonumber(url:match("/posts/(%d+)$"))
        if id then
            return 200, encode_json({ post = item(id) })
        end
        return 200, encode_json({ items = { { post = item(3001) } } })
    end
    local app = open()
    app:onSubstackAppOpen()
    local feed = app.feed
    app:loadFeed(feed, "downloads")
    assert(reads == 2 and #feed.rows == 3 and feed.rows[1].publication == "Letters")
    local metadata = Utils.read_txt(app.cache.saved)
    assert(not metadata:find("body_html") and not metadata:find("user_id") and not metadata:find("alice"))
    assert(feed.rows[1].cloud and not feed.rows[1].cached)
    app:handleArticle(feed, feed.rows[1], true)
    assert(#feed.rows == 3 and feed.rows[1].cached and feed.rows[1].cloud and puts == 0)
    failed = true
    app:refreshFeed(feed)
    assert(#feed.rows == 3 and feed.rows[1].cached and feed.status:find("failed"))
    if shown.timeout then
        ui:close(shown)
    end
    failed = false
    local function save(id)
        local row = app:buildRows("home", nil, { posts = { item(id) } })[1]
        app:handleArticle(feed, row, true)
        assert(app.db:getPost(tostring(id)))
    end
    save(3001)
    assert(
        puts == 1 and lastBookmark == 3001 and app.bookmarks.known["3001"] and not next(app.bookmarks.pending)
    )
    app:refreshFeed(feed)
    assert(#feed.rows == 4 and puts == 1)
    failed = true
    save(3002)
    assert(puts == 2 and app.bookmarks.pending["3002"])
    if shown.timeout then
        ui:close(shown)
    end
    failed = false
    app:refreshFeed(feed)
    assert(puts == 2 and not next(app.bookmarks.pending))
    failed, accepted = true, false
    save(3003)
    if shown.timeout then
        ui:close(shown)
    end
    assert(puts == 3 and app.bookmarks.pending["3003"])
    failed, accepted = false, true
    write(root .. "/substack_cookie.txt", "bob")
    app:refreshFeed(feed)
    assert(not next(app.bookmarks.pending) and puts == 3)
    write(root .. "/substack_cookie.txt", "alice")
    app:refreshFeed(feed)
    assert(puts == 4 and lastBookmark == 3003 and not next(app.bookmarks.pending))
    server[3003] = nil
    app:refreshFeed(feed)
    assert(app.db:getPost("3003") and not app.bookmarks.known["3003"] and puts == 4)
    assert(not app.api.client:bookmark("note_123") and not app.api.client:bookmark("22/../") and puts == 4)
    for _, entry in ipairs(app.db:list()) do
        app.db:removePost(entry.id)
    end
    app:exit(feed)
    print(
        "PASS  Account pagination, mixed Saved, duplicate prevention, bookmark POST, failed page, lost response, retry, account change, offline retention"
    )
end
