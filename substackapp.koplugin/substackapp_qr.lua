-- Draw at an integer module size and reserve a four-module white border.
-- KOReader's older QRMessage defaults to one pixel per module.
local BB = require("ffi/blitbuffer")
local InputContainer = require("ui/widget/container/inputcontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local UI = require("ui/uimanager")
local Screen = require("device").screen
local Text = require("ui/widget/textwidget")
local Font = require("ui/font")
local Input = require("device/input")
local _ = require("gettext")
local QR = InputContainer:extend({ modal = true, covers_fullscreen = true, stop_events_propagation = true })

function QR:init()
    local ok, grid, size = require("ffi/qrencode").qrcode(self.text)
    -- Newer KOReader versions return a flat, reusable FFI matrix.
    -- Copy into the column-major format used by 2026.07.2.
    if ok and type(grid) == "cdata" then
        local cols = {}
        for x = 1, size do
            cols[x] = {}
            for y = 1, size do
                cols[x][y] = grid[(y - 1) * size + x]
            end
        end
        grid = cols
    end
    assert(ok and #grid > 0)
    self.grid = grid
    self.dimen = Geom:new({ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() })
    self.key_events = { DismissCode = { { Input.group.Back } } }
    self.ges_events = { DismissCode = { GestureRange:new({
        ges = "tap",
        range = function()
            return self.dimen
        end,
    }) } }
end

function QR:onSetDimensions(d)
    self.dimen.w, self.dimen.h = d.w, d.h
    UI:setDirty(self, "full")
end

function QR:onDismissCode()
    UI:close(self)
    return true
end

function QR:onShow()
    UI:setDirty(self, "full")
end

function QR:onCloseWidget()
    UI:setDirty(nil, "full")
end

function QR:paintTo(bb, x, y)
    local w, h = self.dimen.w, self.dimen.h
    local band = math.min(Screen:scaleBySize(70), math.floor(h * 0.16))
    local n = #self.grid
    local unit = math.floor(math.min(w, h - 2 * band) / (n + 8))
    local left, top = math.floor((w - n * unit) / 2), math.floor((h - n * unit) / 2)
    local function caption(str, cy, size)
        local t =
            Text:new({ text = str, face = Font:getFace("cfont", size), max_width = w - 30, padding = 0 })
        local dim = t:getSize()
        t:paintTo(bb, x + math.floor((w - dim.w) / 2), y + math.floor(cy - dim.h / 2))
        t:free()
    end
    bb:paintRect(x, y, w, h, BB.COLOR_WHITE)
    caption(self.title, band / 2, 18)
    for col, cells in ipairs(self.grid) do
        for row, value in ipairs(cells) do
            if value >= 0 then
                bb:paintRect(
                    x + left + (col - 1) * unit,
                    y + top + (row - 1) * unit,
                    unit,
                    unit,
                    BB.COLOR_BLACK
                )
            end
        end
    end
    caption(_("Tap anywhere to close"), h - band / 2, 15)
end

return QR
