-- Only fetch previews for the visible screen. Keep compressed bytes, never
-- device-sized rasters, after a card is scrolled off the display.
local Jobs = require("substackapp_jobs")
local UI = require("ui/uimanager")
local Native = require("substackapp_native")
local Media = {}
local cache, queue, total = {}, {}, 0
local function remember(key, data)
    if cache[key] or not data then
        return
    end
    cache[key] = data
    total = total + #data
    queue[#queue + 1] = key
    while total > 4200000 or #queue > 48 do
        local first = table.remove(queue, 1)
        total = total - #cache[first]
        cache[first] = nil
    end
end

function Media.url(url, width)
    if type(url) ~= "string" or #url > 4000 or url:find("[%s%c\\]") then
        return
    end
    -- Use Substack's image resizer for original uploads, including very large
    -- phone pictures. Never send arbitrary third-party URLs to the resizer.
    local original = url:match("^https://substackcdn%.com/image/fetch/[^/]+/(.+)$")
    if original then
        original = original:gsub("%%(%x%x)", function(c)
            return string.char(tonumber(c, 16))
        end)
        if original:match("^https://substack%-post%-media%.s3%.amazonaws%.com/public/") then
            url = original
        end
    end
    if url:match("^https://substack%-post%-media%.s3%.amazonaws%.com/public/") then
        return "https://substackcdn.com/image/fetch/w_" .. width .. ",c_limit,f_jpg,q_auto:good/" .. url
    end
    if
        url:match("^https://substackcdn%.com/")
        or url:match("^https://[%w%-]+%.substackcdn%.com/")
        or url:match("^https://[%w%-]+%.substack%.com/")
    then
        return (url:gsub("f_auto", "f_jpg"):gsub("f_webp", "f_jpg"))
    end
end

function Media.clear(db)
    cache, queue, total = {}, {}, 0
    db:clearPreviews()
end

function Media.load(api, key)
    local bytes = api:downloadData(key)
    if bytes and Native.imageType(bytes) then
        return bytes
    end
end

function Media.cancel(feed)
    Jobs.cancel(feed.pictureJob)
    feed.pictureJob = nil
    if feed.pictureTimer then
        UI:unschedule(feed.pictureTimer)
        feed.pictureTimer = nil
    end
end

function Media.schedule(feed)
    if
        feed.closed
        or feed.gallery
        or feed.dragStart
        or feed.opening
        or feed.pictureJob
        or feed.pictureTimer
        or not UI.scheduleIn
        or feed.owner.settings.feed_images == false
    then
        return
    end
    local function start()
        feed.pictureTimer = nil
        if feed.closed or feed.gallery or feed.dragStart or feed.opening then
            return
        end
        local api = feed.owner.api
        feed.attempted = feed.attempted or {}
        local function request(row, key)
            if not key or cache[key] or feed.attempted[key] then
                return
            end
            local db = feed.owner.db
            if Media.cached(db, key) then
                row.revision = (row.revision or 0) + 1
                feed:refreshRow(row)
                return
            end
            if not feed.owner:online() then
                return
            end
            local job = {}
            feed.pictureJob = job
            job.work = function()
                return Media.load(api, key)
            end
            job.done = function(bytes)
                feed.pictureJob = nil
                if feed.closed then
                    return
                end
                if not bytes then
                    feed.attempted[key] = true
                else
                    Media.store(db, key, bytes)
                end
                if feed.visible[row] then
                    row.revision = (row.revision or 0) + 1
                    feed:refreshRow(row)
                end
                Media.schedule(feed)
            end
            Jobs.submit(job)
            return true
        end
        for pass = 1, 2 do
            for i = math.floor(feed.offset) + 1, #feed.rows do
                local row = feed.rows[i]
                if not feed.visible[row] then
                    break
                end
                if pass == 1 then
                    for n = 1, math.min(2, #(row.photos or {})) do
                        if request(row, Media.url(row.photos[n], 900)) then
                            return
                        end
                    end
                elseif request(row, Media.url(row.avatar, 96)) then
                    return
                end
            end
        end
    end
    feed.pictureTimer = start
    UI:scheduleIn(0.14, start)
end

local function decode(bytes)
    local renderer = require("ui/renderimage")
    return renderer:renderImageData(bytes, #bytes, false)
end
function Media.paint(canvas, url, avatar, x, y, w, h)
    local bytes = cache[Media.url(url, avatar and 96 or 900)]
    if not bytes then
        return false
    end
    local img = Media.decode(bytes)
    if not img then
        return false
    end
    local success = pcall(function()
        local iw, ih = img:getWidth(), img:getHeight()
        local ratio = math.max(w / iw, h / ih)
        local sw, sh = math.ceil(iw * ratio), math.ceil(ih * ratio)
        if sw * sh > 5000000 then
            local fit = math.min(w / iw, h / ih)
            sw, sh = math.max(1, math.floor(iw * fit)), math.max(1, math.floor(ih * fit))
            x, y = x + math.floor((w - sw) / 2), y + math.floor((h - sh) / 2)
            w, h = sw, sh
        end
        img = require("ui/renderimage"):scaleBlitBuffer(img, sw, sh, true)
        canvas:blitFrom(img, x, y, math.floor((sw - w) / 2), math.floor((sh - h) / 2), w, h)
    end)
    if img then
        img:free()
    end
    return success
end
-- Only compressed previews are shared between the gallery and the feed.
function Media.cached(db, key)
    if cache[key] then
        return cache[key]
    end
    local ok, bytes = pcall(db.preview, db, key)
    if ok and bytes and Native.imageType(bytes) then
        remember(key, bytes)
        return bytes
    end
end

function Media.store(db, key, bytes)
    remember(key, bytes)
    pcall(db.storePreview, db, key, bytes)
end

function Media.decode(bytes)
    local ok, img = pcall(decode, bytes)
    if ok then
        return img
    end
end

function Media.view(feed, url, title, failed)
    local key = Media.url(url, 900)
    if not key or feed.viewerJob then
        return failed()
    end
    local function show(bytes)
        if feed.closed then
            return
        end
        if not bytes then
            return failed()
        end
        local img = Media.decode(bytes)
        if not img then
            return failed()
        end
        UI:show(require("ui/widget/imageviewer"):new({
            modal = true,
            fullscreen = true,
            image = img,
            title_text = title,
            image_disposable = true,
        }))
    end
    local db = feed.owner.db
    local stored = Media.cached(db, key)
    if stored then
        return show(stored)
    end
    if not feed.owner:online() then
        return failed()
    end
    Media.cancel(feed)
    local api = feed.owner.api
    feed.viewerJob = {
        priority = true,
        work = function()
            return Media.load(api, key)
        end,
        done = function(bytes)
            feed.viewerJob = nil
            if bytes then
                Media.store(db, key, bytes)
            end
            show(bytes)
        end,
    }
    Jobs.submit(feed.viewerJob)
end
return Media
