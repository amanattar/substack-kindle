-- Keep KOReader's image viewer (zoom, rotation, edge taps and page keys).
-- Its list accepts synchronous image providers. A missing photo gets a
-- temporary frame while the network worker fetches compressed bytes.
local ImageViewer = require("ui/widget/imageviewer")
local UI = require("ui/uimanager")
local Screen = require("device").screen
local Media = require("substackapp_media")
local Jobs = require("substackapp_jobs")
local _ = require("gettext")

local Gallery = ImageViewer:extend({
    modal = true,
    fullscreen = true,
    images_keep_pan_and_zoom = false,
})

local function placeholder(text)
    local BB = require("ffi/blitbuffer")
    local w = math.min(Screen:getWidth(), Screen:getHeight())
    local h = Screen:getWidth() > Screen:getHeight() and math.floor(w / 2) or w
    local img = BB.new(w, h, BB.TYPE_BB8)
    img:fill(BB.COLOR_WHITE)
    local label = require("ui/widget/textwidget"):new({
        text = text,
        face = require("ui/font"):getFace("cfont", 17),
        max_width = math.floor(w * 0.9),
    })
    local size = label:getSize()
    label:paintTo(img, math.floor((w - size.w) / 2), math.floor((h - size.h) / 2))
    label:free()
    return img
end

local function heading(self, index)
    return index .. " / " .. #self.photos .. "   ·   " .. self.author
end

-- Zoom and auto-rotation depend on each photo's dimensions. Don't
-- inherit those of the preceding image or of a loading placeholder.
function Gallery:fit(img)
    self.scale_factor, self._scale_to_fit = 0, true
    self._center_x_ratio, self._center_y_ratio = 0.5, 0.5
    self._min_scale_factor, self._max_scale_factor = nil, nil
    self.rotated = img
            and G_reader_settings:readSetting("imageviewer_rotate_auto_for_best_fit") == true
            and (Screen:getWidth() > Screen:getHeight()) ~= (img:getWidth() > img:getHeight())
        or false
end

function Gallery:frame(index)
    local key = Media.url(self.photos[index], 900)
    local bytes = key and Media.cached(self.feed.owner.db, key)
    local img = bytes and Media.decode(bytes)
    self:fit(img)
    self.waiting = not bytes and key and self.feed.owner:online() and key or nil
    return img or placeholder(self.waiting and _("Loading photo…") or _("Photo unavailable"))
end

function Gallery:init()
    local images = { image_disposable = true }
    for i = 1, #self.photos do
        images[i] = function()
            return self:frame(i)
        end
    end
    -- KOReader always initializes from slot 1. Decode only the tapped
    -- thumbnail, then restore the original order for backward navigation.
    local first = images[1]
    images[1] = images[self.start]
    self.image, self.title_text = images, heading(self, self.start)
    ImageViewer.init(self)
    self.main_frame.bordersize = 0
    images[1] = first
    self._images_list_cur = self.start
    self.progress_bar:setPercentage((self.start - 1) / (#images - 1))
end

function Gallery:requestPhoto()
    local owner = self.feed.owner
    local key = self.waiting
    if not key and owner:online() then
        -- At most one speculative download, never a second decoded bitmap.
        local nextPhoto = self.photos[self._images_list_cur + 1]
        key = Media.url(nextPhoto, 900)
        if key and Media.cached(owner.db, key) then
            key = nil
        end
    end
    if self.job and self.job.key == key then
        return -- an in-flight prefetch has become the selected image
    end
    Jobs.cancel(self.job)
    self.job = nil
    if not key then
        return
    end
    local api = owner.api
    local job = { key = key, priority = self.waiting ~= nil }
    self.job = job
    job.work = function()
        return Media.load(api, key)
    end
    job.done = function(bytes)
        if self.job ~= job or self.feed.closed or self.feed.gallery ~= self then
            return
        end
        self.job = nil
        if bytes then
            Media.store(owner.db, key, bytes)
            if key == self.photos[1] or key == self.photos[2] then
                self.row.revision = (self.row.revision or 0) + 1
            end
        end
        if self.waiting == key then
            self.waiting = nil
            local img = bytes and Media.decode(bytes)
            self:fit(img)
            self.image:free()
            self.image = img or placeholder(_("Photo unavailable"))
            self:update()
            if img then
                self:requestPhoto()
            end
        end
    end
    Jobs.submit(job)
end

function Gallery:switchToImageNum(index)
    if not self.photos[index] or self._images_list_cur == index then
        return
    end
    self.title_text = heading(self, index)
    self.title_bar:setTitle(self.title_text, true)
    ImageViewer.switchToImageNum(self, index)
    self:requestPhoto()
end

function Gallery:_refreshScaleFactor()
    -- A zoom gesture can arrive between switching photos and repainting.
    -- getSize renders the bitmap KOReader needs to compute zoom limits.
    if self.scale_factor == 0 then
        self._image_wg:getSize()
    end
    ImageViewer._refreshScaleFactor(self)
end

function Gallery:onSwipe(arg, ges)
    if self.scale_factor == 0 then
        if ges.direction == "west" then
            self:onShowNextImage()
            return true
        elseif ges.direction == "east" then
            self:onShowPrevImage()
            return true
        end
    end
    return ImageViewer.onSwipe(self, arg, ges)
end

function Gallery:onCloseWidget()
    Jobs.cancel(self.job)
    self.job = nil
    self.feed.gallery = nil
    -- KOReader defers refresh rectangles until repaint. Rapidly closing
    -- a still-loading gallery can skip its first paint altogether.
    self.main_frame.dimen = self.main_frame.dimen or self.region
    ImageViewer.onCloseWidget(self)
    Media.schedule(self.feed)
end

function Gallery.open(feed, row, index, author)
    Media.cancel(feed)
    local viewer = Gallery:new({
        feed = feed,
        row = row,
        photos = row.photos,
        start = index,
        author = author or _("Photos"),
    })
    feed.gallery = viewer
    UI:show(viewer)
    viewer:requestPhoto()
end

return Gallery
