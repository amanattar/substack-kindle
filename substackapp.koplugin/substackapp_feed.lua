-- Continuous, variable-height feed. Only visible articles need a raster.
local InputContainer = require("ui/widget/container/inputcontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local UI = require("ui/uimanager")
local Screen = require("device").screen
local Font = require("ui/font")
local Text = require("ui/widget/textwidget")
local Box = require("ui/widget/textboxwidget")
local Icon = require("ui/widget/iconwidget")
local BB = require("ffi/blitbuffer")
local Input = require("device/input")
local _ = require("gettext")
local Media = require("substackapp_media")
local Social = require("substackapp_social")
local Feed = InputContainer:extend({
    name = "substackapp_feed",
    covers_fullscreen = true,
    modal = true,
    stop_events_propagation = true,
})
local black, white, muted, line = BB.COLOR_BLACK, BB.COLOR_WHITE, BB.COLOR_DARK_GRAY, BB.COLOR_LIGHT_GRAY
local tabs = {
    { "home", _("Home") },
    { "inbox", _("Read") },
    { "following", _("Following") },
    { "downloads", _("Saved") },
}
local titles = { following = _("Following"), demo = _("Demo feed") }
local floor, min, max = math.floor, math.min, math.max
local function round(n)
    return floor(n + 0.5)
end
local function s(n)
    return Screen:scaleBySize(n)
end
local function face(size, serif)
    return (serif and Font:getFace("NotoSerif-Regular.ttf", size)) or Font:getFace("cfont", size)
end
local function label(b, text, x, y, w, h, size, bold, color, align)
    if w <= 0 then
        return
    end
    local t = Text:new({
        text = text or "",
        padding = 0,
        face = face(size),
        max_width = w,
        bold = bold or false,
        fgcolor = color or black,
    })
    local dim = t:getSize()
    if align == "center" then
        x = x + round((w - dim.w) / 2)
    elseif align == "right" then
        x = x + w - dim.w
    end
    t:paintTo(b, x, y + round((h - dim.h) / 2))
    t:free()
end
local function icon(b, name, x, y, w, h, size)
    local v = Icon:new({ width = size, height = size, alpha = true, icon = name })
    v:paintTo(b, x + round((w - size) / 2), y + round((h - size) / 2))
    v:free()
end
local function paragraph(text, w, size, bold, height, color)
    return Box:new({
        face = face(size, bold),
        text = text,
        bold = bold,
        width = w,
        height = height,
        height_adjust = true,
        height_overflow_show_ellipsis = true,
        line_height = 0.2,
        alignment = "left",
        auto_para_direction = true,
        fgcolor = color or (bold and black or muted),
        bgcolor = color == white and black or white,
    })
end

function Feed:init()
    self.dimen = Geom:new({ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() })
    self.heights = setmetatable({}, { __mode = "k" })
    self.ges_events = {}
    for key, kind in pairs({
        FeedTap = "tap",
        FeedHold = "hold",
        FeedSwipe = "swipe",
        FeedPan = "pan",
        FeedRelease = "pan_release",
    }) do
        self.ges_events[key] = {
            GestureRange:new({
                ges = kind,
                rate = kind == "pan" and 8 or nil,
                range = function()
                    return self.dimen
                end,
            }),
        }
    end
    self.key_events = { FeedBack = { { Input.group.Back } } }
    self.rows, self.offset, self.mode, self.hits, self.tiles, self.positions = {}, 0, "home", {}, {}, {}
end

function Feed:refresh()
    if not self.closed then
        UI:setDirty(self, "ui", self.dimen)
    end
end
function Feed:refreshRow(row)
    local bounds = self.visible and self.visible[row]
    if bounds and not self.closed then
        UI:setDirty(self, "ui", bounds)
    end
end
function Feed:prune(keep)
    for row, tile in pairs(self.tiles) do
        if not keep or not keep[row] then
            tile.image:free()
            self.tiles[row] = nil
        end
    end
end
function Feed:onCloseWidget()
    self.closed = true
    if self.pausedBook then
        self.pausedBook:onReadingResumed()
        self.pausedBook = nil
    end
    self:prune()
    self.owner:cancelList(self)
    self.owner:cancelOpen(self)
    if self.owner.feed == self then
        self.owner.feed = nil
        self.owner.api, self.owner.bookmarks = nil, nil
    end
    UI:setDirty(nil, "ui")
end
function Feed:onFeedBack()
    if self.handoff then
        return true
    end
    if self.owner:cancelOpen(self) then
        return true
    end
    if self.pub then
        local origin = self.origin or { mode = "following", offset = self.followOffset }
        self.origin = nil
        self.owner:loadFeed(self, origin.mode, nil, false, origin.offset)
    elseif titles[self.mode] then
        self.owner:loadFeed(self, "home", nil, false, self.positions.home)
    else
        self.owner:exit(self)
    end
    return true
end
function Feed:onSetDimensions(d)
    self:prune()
    self.heights = setmetatable({}, { __mode = "k" })
    self.dragStart = nil
    self.dimen.w, self.dimen.h = d.w, d.h
    self:refresh()
end

-- A tile caches layout and glyph rendering across repeated pan events.
-- Draw the controls from small local paths. They don't depend on emoji fonts,
-- network assets, or a particular KOReader icon theme.
local paths = {
    heart = "M12 21L3.6 12.2C-1.5 5.3 6.7 -0.8 12 6.1C17.3 -0.8 25.5 5.3 20.4 12.2Z",
    replies = "M4 17C-2 7 7 -1 16 3C26 7 22 23 10 21L3 22Z",
    restack = "M2 13V8Q2 5 5 5H18M15 2L18 5L15 8M22 11V16Q22 19 19 19H6M9 16L6 19L9 22",
    share = "M12 15V2M7 7L12 2L17 7M4 12V19Q4 21 6 21H18Q20 21 20 19V12",
    download = "M12 2V16M6 10L12 16L18 10M3 16V21H21V16",
    saved = "M5 3Q5 2 6 2H18Q19 2 19 3V22L12 17L5 22Z",
    home = "M2 11L12 2L22 11V21H15V15H9V21H2Z",
    inbox = "M12 6Q7 3 2 4V19Q7 18 12 21Q17 18 22 19V4Q17 3 12 6V21",
    following = "M15 8A4 4 0 1 1 7 8A4 4 0 1 1 15 8M3 21Q3 14 11 14Q19 14 19 21M18 5Q23 8 18 11M20 15Q23 16 23 20",
}
local symbols = {}
local function symbol(b, name, x, y, size, filled)
    local key = name .. size .. tostring(filled)
    if symbols[key] == nil then
        local svg = string.format(
            [=[<svg xmlns="http://www.w3.org/2000/svg" width="%d" height="%d" viewBox="0 0 24 24"><rect width="24" height="24" fill="white"/><path d="%s" fill="%s" stroke="black" stroke-width="1.8" stroke-linejoin="round" stroke-linecap="round"/></svg>]=],
            size,
            size,
            paths[name],
            filled and "black" or "none"
        )
        local ok, img = pcall(function()
            return require("ui/renderimage"):renderImageData(svg, #svg, false, size, size)
        end)
        symbols[key] = ok and img or false
    end
    local img = symbols[key]
    if img then
        b:blitFrom(img, x, y, 0, 0, min(size, img:getWidth()), min(size, img:getHeight()))
    else
        local fallback = {
            heart = filled and "♥" or "♡",
            replies = "…",
            restack = "↻",
            share = "↑",
            download = "↓",
            saved = filled and "★" or "☆",
        }
        label(b, fallback[name] or "·", x, y, size, size, 16, true, black, "center")
    end
end
local function corners(b, x, y, w, h, r)
    for i = 0, r - 1 do
        local n = round(r - math.sqrt(r * r - (r - i - 0.5) ^ 2))
        if n > 0 then
            b:paintRect(x, y + i, n, 1, white)
            b:paintRect(x + w - n, y + i, n, 1, white)
            b:paintRect(x, y + h - 1 - i, n, 1, white)
            b:paintRect(x + w - n, y + h - 1 - i, n, 1, white)
        end
    end
end
local function count(n)
    if not n or n < 1 then
        return ""
    end
    if n < 1000 then
        return tostring(n)
    end
    return (string.format("%.1f", n / 1000):gsub("%.0$", "")) .. "K"
end
local actions = { "heart", "replies", "restack", "share" }
function Feed:tile(index)
    local row = self.rows[index]
    local p = row.post or {}
    local state = table.concat({
        row.opening and "open"
            or row.saving and "saving"
            or row.cached and "saved"
            or row.failed and "failed"
            or row.fav and "fav"
            or "",
        row.cloud and "cloud" or "",
        row.pending and "pending" or "",
        row.revision or 0,
        p.liked and "yes" or "no",
        row.reacting and "busy" or "",
        row.thread and "waiting" or "",
    }, ":")
    local old = self.tiles[row]
    if old then
        if old.state == state then
            return old
        end
        old.image:free()
    end
    local w, pad, header = self.dimen.w, s(16), s(60)
    local width = w - pad * 2
    local social = self.mode ~= "downloads" and not row.pub and not p.demo and Social.link(p) ~= nil
    local actionH = social and s(48) or s(12)
    local show = self.owner.settings.feed_images ~= false
    local photos = show and row.photos or {}
    local n = min(2, #photos)
    local photoH = n == 0 and 0
        or round(
            min(
                self.dimen.h * 0.53,
                width * (row.note and (n == 2 and 0.65 or min(1.2, max(0.5, p.ratio or 0.8))) or 0.47)
            )
        )
    local cover = not row.note and n > 0
    local inset = cover and s(13) or 0
    local ink = cover and white or black
    local title, excerpt, note
    local h = header
    if not row.pub then
        if row.note then
            if row.note ~= "" or n == 0 then
                note =
                    paragraph(row.note ~= "" and row.note or _("Photo Note"), width, 17, false, s(218), black)
                h = h + note:getSize().h + s(10)
            end
        else
            title = paragraph(row.title, width - 2 * inset, 21, true, s(88), ink)
            h = h + title:getSize().h + 2 * inset
            if row.subtitle and row.subtitle ~= "" and row.subtitle ~= row.title then
                excerpt =
                    paragraph(row.subtitle, width - 2 * inset, 15, false, s(50), cover and white or muted)
                h = h + s(5) + excerpt:getSize().h
            end
        end
        h = h + photoH + actionH
    end
    h = h + s(4)
    local b = BB.new(w, h, self.pixelType)
    b:fill(white)
    local tile = {
        image = b,
        h = h,
        state = state,
        header = header,
        action = s(65),
        social = social,
        actionH = actionH,
        photoH = photoH,
        n = n,
        pad = pad,
    }
    if row.pub then
        label(b, row.title, pad, 0, width - s(48), header, 19, true)
        icon(b, row.fav and "star.full" or "star.empty", w - pad - s(44), 0, s(44), header, s(24))
    else
        local name = row.byline and row.byline ~= "" and row.byline or row.publication
        local side, by = s(36), s(11)
        if not (show and row.avatar and Media.paint(b, row.avatar, true, pad, by, side, side)) then
            b:paintRect(pad, by, side, side, black)
            local initial = (name:match("^[%z\1-\127\194-\244][\128-\191]*") or "S"):upper()
            label(b, initial, pad, by, side, side, 17, true, white, "center")
        end
        corners(b, pad, by, side, side, floor(side / 2))
        local left = pad + side + s(10)
        local meta = {}
        if row.pending then
            meta[#meta + 1] = _("Offline · Sync pending")
        elseif row.cloud then
            meta[#meta + 1] = row.cached and _("Substack · Offline") or _("On Substack")
        elseif self.mode == "downloads" then
            meta[#meta + 1] = _("Kindle only")
        end
        if row.publication ~= name then
            meta[#meta + 1] = row.publication
        end
        if row.date and row.date ~= "" then
            meta[#meta + 1] = row.date
        end
        if row.words and row.words > 0 then
            meta[#meta + 1] = math.ceil(row.words / 220) .. " " .. _("min")
        end
        local available = w - left - tile.action
        label(b, row.opening and _("Opening…") or name, left, s(7), available, s(24), 16, true)
        label(b, table.concat(meta, "  ·  "), left, s(30), available, s(20), 13, false, muted)
        if row.saving or row.failed then
            label(
                b,
                row.saving and _("Saving…") or _("Retry"),
                w - tile.action,
                0,
                tile.action,
                header,
                13,
                true,
                black,
                "center"
            )
        else
            symbol(
                b,
                row.cloud and not row.cached and "download" or "saved",
                w - pad - s(21),
                s(18),
                s(21),
                row.cached
            )
        end
        local y = header
        if note then
            note:paintTo(b, pad, y)
            y = y + note:getSize().h + s(10)
            note:free()
        end
        tile.photoY = y
        for i = 1, n do
            local pw = n == 2 and floor((width - s(5)) / 2) or width
            local x = pad + (i - 1) * (pw + s(5))
            if not Media.paint(b, photos[i], false, x, y, pw, photoH) then
                b:paintRect(x, y, pw, photoH, line)
                label(
                    b,
                    (self.offline or self.attempted and self.attempted[Media.url(photos[i], 900)])
                            and _("Photo")
                        or _("Loading photo…"),
                    x,
                    y,
                    pw,
                    photoH,
                    14,
                    false,
                    muted,
                    "center"
                )
            end
            if i == 2 and #photos > 2 then
                b:paintRect(x + pw - s(56), y + photoH - s(36), s(46), s(26), black)
                label(
                    b,
                    "+" .. (#photos - 2),
                    x + pw - s(56),
                    y + photoH - s(36),
                    s(46),
                    s(26),
                    15,
                    true,
                    white,
                    "center"
                )
            end
            if row.note then
                corners(b, x, y, pw, photoH, s(9))
            end
        end
        y = y + photoH
        tile.bar = h - actionH - s(4)
        if title then
            if cover then
                b:paintRect(pad, y, width, tile.bar - y, black)
            end
            y = y + inset
            title:paintTo(b, pad + inset, y)
            y = y + title:getSize().h
            title:free()
            if excerpt then
                excerpt:paintTo(b, pad + inset, y + s(5))
                excerpt:free()
            end
            if cover then
                corners(b, pad, header, width, tile.bar - header, s(9))
            end
        end
        if social then
            local counts = {
                row.reacting and "…" or count(p.likes),
                row.thread and "…" or count(p.replies),
                count(p.restacks),
                "",
            }
            for i, key in ipairs(actions) do
                local x = pad + round(width * (i - 1) / 4)
                symbol(b, key, x, tile.bar + s(13), s(21), i == 1 and p.liked)
                label(b, counts[i], x + s(26), tile.bar, floor(width / 4) - s(26), actionH, 14, false, muted)
            end
        end
    end
    b:paintRect(0, h - s(2), w, s(2), line)
    self.tiles[row], self.heights[row] = tile, h
    return tile
end

-- The measurements are inexpensive to retain. Repeated drags near the end
-- can check the bottom boundary without painting offscreen rows each time.
function Feed:heightAt(i)
    return self.heights[self.rows[i]] or self:tile(i).h
end

-- Offset is the first visible article's zero-based index plus the fraction
-- already scrolled offscreen. It survives changes in font metrics and width.
function Feed:shift(offset, pixels)
    if #self.rows == 0 then
        return 0
    end
    local i = min(#self.rows, floor(offset) + 1)
    local h = self:heightAt(i)
    local dy = round((offset - floor(offset)) * h) + pixels
    while dy >= h and i < #self.rows do
        dy = dy - h
        i = i + 1
        h = self:heightAt(i)
    end
    while dy < 0 and i > 1 do
        i = i - 1
        h = self:heightAt(i)
        dy = dy + h
    end
    return i - 1 + max(0, min(h - 1, dy)) / h
end
function Feed:scroll(start, delta, dragging)
    if not self.viewport or self.opening or self.handoff then
        return true
    end
    if #self.rows == 0 then
        if self.cursor and delta > 0 and not dragging then
            self.owner:more(self, false)
        end
        return true
    end
    local height = self.viewport.h
    delta = max(-height * 2, min(height * 2, round(delta)))
    local requested = self:shift(start, delta)
    local pastEnd = self.limit and requested > self.limit
    self.offset = self.limit and min(self.limit, requested) or requested
    if not dragging and self.cursor and delta > 0 and (self.nearEnd or pastEnd) then
        self.owner:more(self, pastEnd and start == self.limit)
    end
    UI:setDirty(self, dragging and "fast" or "ui", self.viewport)
    return true
end
function Feed:advanceAfterLoad()
    self.limit = nil
    if self.viewport and self.offset > 0 then
        self.offset = self:shift(self.offset, round(self.viewport.h * 0.65))
    end
end
function Feed:onFeedPan(_, g)
    if not g.relative or math.abs(g.relative.y) < math.abs(g.relative.x or 0) then
        return true
    end
    self.dragStart = self.dragStart or self.offset
    self.dragY = g.start_pos and g.start_pos.y or g.pos.y - g.relative.y
    self.dragDelta = -g.relative.y
    return self:scroll(self.dragStart, self.dragDelta, true)
end
function Feed:onFeedRelease(_, g)
    if not self.dragStart then
        return true
    end
    local start = self.dragStart
    self.dragStart = nil
    return self:scroll(start, g.pos and self.dragY - g.pos.y or self.dragDelta, false)
end
function Feed:onFeedSwipe(_, g)
    local start = self.dragStart or self.offset
    self.dragStart = nil
    if not self.viewport then
        return true
    end
    local dir = g.direction or ""
    local sign = dir:find("north") and 1 or dir:find("south") and -1
    if not sign then
        return self:scroll(start, 0, false)
    end
    local distance = g.end_pos and g.pos and math.abs(g.pos.y - g.end_pos.y) or g.distance
    local dy = distance and max(s(15), distance * 1.32) or self.viewport.h * 0.83
    return self:scroll(start, sign * dy, false)
end
function Feed:touch(g, held)
    if self.closed or self.handoff then
        return true
    end
    self.dragStart = nil
    local x, y = g.pos.x - self.dimen.x, g.pos.y - self.dimen.y
    for _, r in ipairs(self.hits) do
        if x >= r.x and x < r.x + r.w and y >= r.y and y < r.y + r.h then
            local action = held and r.hold or (not held and r.tap)
            if action then
                action()
            end
            break
        end
    end
    return true
end
function Feed:onFeedTap(_, g)
    return self:touch(g, false)
end
function Feed:onFeedHold(_, g)
    return self:touch(g, true)
end

function Feed:paintTo(bb, ox, oy)
    self.dimen.x, self.dimen.y = ox, oy
    local w, h = self.dimen.w, self.dimen.h
    self.pixelType = bb:getType()
    self.hits, self.visible = {}, {}
    local function hit(x, y, width, height, tap, hold)
        if height > 0 and width > 0 then
            self.hits[#self.hits + 1] = { x = x, y = y, w = width, h = height, tap = tap, hold = hold }
        end
    end
    local head, pad, tabH = s(52), s(16), s(58)
    local refreshW = s(88)
    local refreshX = w - head - refreshW
    local searchX = refreshX - head
    local compose = self.mode == "home" and w >= s(406)
    local titleEnd = searchX - (compose and head or 0)
    bb:paintRect(ox, oy, w, h, white)
    icon(
        bb,
        (self.pub or titles[self.mode] or self.opening) and "chevron.left" or "close",
        ox,
        oy,
        head,
        head,
        s(24)
    )
    hit(0, 0, head, head, function()
        self:onFeedBack()
    end)
    if self.mode == "home" and not self.pub then
        local lx, ly = ox + head, oy + s(14)
        bb:paintRect(lx, ly, s(20), s(2), black)
        bb:paintRect(lx, ly + s(5), s(20), s(2), black)
        for k = 0, s(20) - 1 do
            bb:paintRect(lx + k, ly + s(10), 1, s(14) - round(min(k, s(20) - 1 - k) * 0.55), black)
        end
        label(bb, "Substack", ox + head + s(28), oy, titleEnd - head - s(28), head, 21, true)
    else
        label(
            bb,
            self.pub and self.pub.name
                or titles[self.mode]
                or (self.mode == "downloads" and (_("Saved") .. " · " .. #self.rows) or _("Read")),
            ox + head,
            oy,
            titleEnd - head,
            head,
            21,
            true
        )
    end
    if compose then
        icon(bb, "plus", ox + titleEnd, oy, head, head, s(22))
        hit(titleEnd, 0, head, head, function()
            Social.compose(self.owner, self)
        end)
    end
    icon(bb, "appbar.search", ox + searchX, oy, head, head, s(22))
    hit(searchX, 0, head, head, function()
        self.owner:findInFeed(self)
    end)
    local button = bb.paintRoundedRect or bb.paintRect
    button(bb, ox + refreshX, oy + s(9), refreshW, s(34), black, s(17))
    local busy = self.loading and not self.loading.append
    label(
        bb,
        busy and _("Loading…") or _("Refresh"),
        ox + refreshX,
        oy,
        refreshW,
        head,
        14,
        true,
        white,
        "center"
    )
    hit(refreshX, 0, refreshW, head, function()
        self.owner:refreshFeed(self)
    end)
    icon(bb, "appbar.menu", ox + w - head, oy, head, head, s(24))
    hit(w - head, 0, head, head, function()
        self.owner:options(self)
    end)
    local top, bottom = head, h - tabH
    bb:paintRect(ox, oy + top - s(1), w, s(1), line)
    bb:paintRect(ox, oy + bottom, w, s(1), line)
    for i, tab in ipairs(tabs) do
        local x = round(w * (i - 1) / #tabs)
        local tw = round(w * i / #tabs) - x
        local selected = tab[1] == self.mode and not self.pub
        symbol(
            bb,
            tab[1] == "downloads" and "saved" or tab[1],
            ox + x + round((tw - s(21)) / 2),
            oy + bottom + s(8),
            s(21),
            selected and (i == 1 or i == 4)
        )
        label(
            bb,
            tab[2],
            ox + x,
            oy + bottom + s(30),
            tw,
            s(23),
            13,
            selected,
            selected and black or muted,
            "center"
        )
        if selected then
            bb:paintRect(ox + x + round(tw * 0.24), oy + bottom, round(tw * 0.52), s(3), black)
        end
        hit(x, bottom, tw, tabH, function()
            if selected then
                self.offset = 0
                self:refresh()
                return
            end
            self.positions[self.mode] = self.offset
            self.owner:loadFeed(self, tab[1], nil, false, self.positions[tab[1]])
        end)
    end
    local status = self.status
    if status and status ~= "" and not status:match("^%d") and self.mode ~= "demo" then
        label(bb, status, ox + pad, oy + top, w - 2 * pad, s(28), 14, false, muted, "center")
        top = top + s(28)
    end
    local height = bottom - top
    self.viewport = Geom:new({ x = ox, y = oy + top, w = w, h = height })
    local footer = self.cursor and s(48) or 0
    self.limit = nil
    self.nearEnd = false
    if #self.rows == 0 then
        self.offset = 0
        local y = top + max(0, round((height - s(170)) / 2))
        label(
            bb,
            self.loading and _("Loading feed…") or self.empty,
            ox + pad,
            oy + y,
            w - 2 * pad,
            s(34),
            18,
            true,
            black,
            "center"
        )
        if not self.loading then
            label(bb, self.hint, ox + pad, oy + y + s(34), w - 2 * pad, s(30), 14, false, muted, "center")
            if self.offerSample then
                local bw, bh = min(w - 2 * pad, s(220)), s(44)
                local x = round((w - bw) / 2)
                y = y + s(70)
                bb:paintRect(ox + x, oy + y, bw, bh, black)
                label(bb, _("Connect Substack"), ox + x, oy + y, bw, bh, 16, true, white, "center")
                hit(x, y, bw, bh, function()
                    self.owner:setup()
                end)
                label(bb, _("Try demo feed"), ox + x, oy + y + bh, bw, bh, 16, true, black, "center")
                hit(x, y + bh, bw, bh, function()
                    self.owner:loadFeed(self, "demo")
                end)
            end
        end
    else
        -- Compute the bottom stop only when the last few rows can be visible.
        self.nearEnd = #self.rows - floor(self.offset) <= math.ceil(height / s(60)) + 3
        if self.nearEnd then
            self.limit = self:shift(#self.rows - 1, self:heightAt(#self.rows) + footer - height)
            self.offset = min(self.offset, self.limit)
        end
        local first = floor(self.offset) + 1
        local y = top - round((self.offset - first + 1) * self:tile(first).h)
        for index = first, #self.rows do
            if y >= bottom then
                break
            end
            local row = self.rows[index]
            local tile = self:tile(index)
            local lo, hi = max(top, y), min(bottom, y + tile.h)
            if hi > lo then
                bb:blitFrom(tile.image, ox, oy + lo, 0, lo - y, w, hi - lo)
                self.visible[row] = Geom:new({ x = ox, y = oy + lo, w = w, h = hi - lo })
                local edge = w - tile.action
                if row.pub then
                    local fav = function()
                        self.owner:toggleFavourite(row.pub, self)
                    end
                    hit(edge, lo, tile.action, hi - lo, fav)
                    hit(0, lo, edge, hi - lo, function()
                        self.followOffset = self.offset
                        self.owner:loadFeed(self, "following", row.pub)
                    end, fav)
                else
                    local mid = min(hi, max(lo, y + tile.header))
                    local save = function()
                        self.owner:handleArticle(self, row, true)
                    end
                    local read = function()
                        self.owner:openPost(self, row)
                    end
                    hit(edge, lo, tile.action, mid - lo, save)
                    if row.source and row.source.subdomain and not self.pub then
                        hit(0, lo, edge, mid - lo, function()
                            self.owner:publication(self, row.source)
                        end)
                    else
                        hit(0, lo, edge, mid - lo, read, save)
                    end
                    if tile.social then
                        local bar, stop = max(mid, y + tile.bar), min(hi, y + tile.bar + tile.actionH)
                        for i = 1, 4 do
                            local x = tile.pad + round((w - 2 * tile.pad) * (i - 1) / 4)
                            hit(x - s(6), bar, round((w - 2 * tile.pad) / 4), stop - bar, function()
                                self.owner:action(self, row, i)
                            end)
                        end
                    end
                    if row.note and tile.n > 0 then
                        local start = max(mid, y + tile.photoY)
                        local stop = min(hi, y + tile.photoY + tile.photoH)
                        for i = 1, tile.n do
                            hit(
                                round((i - 1) * w / tile.n),
                                start,
                                round(w / tile.n),
                                stop - start,
                                function()
                                    self.owner:photo(self, row, i)
                                end,
                                save
                            )
                        end
                    end
                    hit(0, mid, w, min(hi, y + tile.bar) - mid, read, save)
                end
            end
            y = y + tile.h
        end
    end
    if self.cursor then
        local y = bottom - footer
        if #self.rows == 0 or self.offset == self.limit then
            label(
                bb,
                self.loading and _("Loading…") or _("Load more"),
                ox,
                oy + y,
                w,
                footer,
                15,
                true,
                black,
                "center"
            )
            hit(0, y, w, footer, function()
                self.owner:more(self, true)
            end)
        end
    end
    self:prune(self.visible)
    if not self.handoff and self.mode ~= "demo" and self.mode ~= "downloads" then
        Media.schedule(self)
    end
end
return Feed
