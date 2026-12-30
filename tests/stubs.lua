-- Minimal stand-ins for the device. File, SQLite and ZIP calls go to Python.
package.path = "substackapp.koplugin/?.lua"
local m = package.loaded
m.gettext = function(x)
    return x
end
m.json = { encode = encode_json, decode = decode_json }
m.logger = {
    warn = function(_, why)
        error(why or "unexpected warning")
    end,
}
m["ffi/sha2"] = {
    sha256 = function(s)
        return "test-" .. #s .. "-" .. s:byte(-1)
    end,
}
m["ffi/util"] = {
    realpath = function(p)
        return p
    end,
}
m.datastorage = {
    getSettingsDir = function()
        return root
    end,
}
m["libs/libkoreader-lfs"] = {
    attributes = attributes,
    mkdir = mkdir,
    dir = function(p)
        local files = ls(p)
        local i = 0
        return function()
            i = i + 1
            return files[i]
        end
    end,
}
m.util = { htmlEntitiesToUtf8 = decode_entities }
m["ffi/archiver"] = {
    Writer = {
        new = function()
            local method
            return {
                open = function(_, path, k)
                    assert(k == "epub")
                    begin_zip(path)
                    return true
                end,
                setZipCompression = function(_, s)
                    method = s
                    return true
                end,
                addFileFromMemory = function(_, n, data)
                    add_entry(n, data, method)
                    return true
                end,
                close = function()
                    end_zip()
                end,
            }
        end,
    },
    Reader = {
        new = function()
            return {
                open = function()
                    return true
                end,
                iterate = function()
                    local list = entries()
                    local i = 0
                    return function()
                        i = i + 1
                        local k = list[i]
                        if k then
                            return { path = k }
                        end
                    end
                end,
                close = function() end,
            }
        end,
    },
}
m["lua-ljsqlite3/init"] = {
    open = function()
        return {
            close = function() end,
            exec = function(_, query)
                sql(query)
            end,
            prepare = function(_, query)
                local args = {}
                return {
                    bind = function(self, ...)
                        args = { ... }
                        return self
                    end,
                    close = function() end,
                    step = function()
                        return sql(query, unpack(args))[1]
                    end,
                    rows = function()
                        local rows = sql(query, unpack(args))
                        local i = 0
                        return function()
                            i = i + 1
                            return rows[i]
                        end
                    end,
                }
            end,
        }
    end,
}
m.readhistory = {
    addItem = function(self, path)
        self.last = path
    end,
    updateLastBookTime = function(self)
        self.touched = true
    end,
    removeItemByPath = function(_, path)
        removed = path
    end,
}
local Widget = {}
function Widget:extend(proto)
    return setmetatable(proto or {}, { __index = self })
end
function Widget:new(opts)
    local object = self:extend(opts)
    if object.init then
        object:init()
    end
    return object
end
m["ui/widget/container/widgetcontainer"] = Widget
m["ui/widget/container/inputcontainer"] = Widget
m["ui/geometry"] = Widget
m["ui/gesturerange"] = Widget
-- KOReader places modal windows above every ordinary dialog, regardless of
-- show order. A dialog behind a full-screen feed cannot receive the next tap.
local layers = { normal = {}, modal = {} }
local function current()
    shown = layers.modal[#layers.modal] or layers.normal[#layers.normal]
end
m["ui/uimanager"] = {
    show = function(_, o)
        local layer = o.modal and layers.modal or layers.normal
        layer[#layer + 1] = o
        current()
    end,
    close = function(_, o)
        if o.onCloseWidget then
            o:onCloseWidget()
        end
        local layer = o.modal and layers.modal or layers.normal
        for i = #layer, 1, -1 do
            if layer[i] == o then
                table.remove(layer, i)
            end
        end
        current()
    end,
    getTopmostVisibleWidget = function()
        return shown
    end,
    isWidgetShown = function(_, o)
        for _, layer in pairs(layers) do
            for _, widget in ipairs(layer) do
                if widget == o then
                    return true
                end
            end
        end
        return false
    end,
    setDirty = function() end,
    forceRePaint = function() end,
    nextTick = function(_, cb)
        cb()
    end,
}
m["ui/widget/infomessage"] = Widget:extend({ modal = true })
m["ui/widget/confirmbox"] = Widget:extend({ modal = true })
m["ui/widget/buttondialog"] = Widget
m["ui/widget/inputdialog"] = Widget:extend({
    onShowKeyboard = function(self)
        self.keyboard_open = true
    end,
    getInputValue = function(self)
        return self.input
    end,
})
m["ui/network/manager"] = {
    isConnected = function()
        return online
    end,
}
m["apps/filemanager/filemanagerutil"] = {
    getHomeFolder = function()
        return "/books"
    end,
    openFile = function(_, path, _, flag)
        opened = path
        assert(flag)
    end,
}
m["apps/reader/readerui"] = {
    showReader = function(_, path, provider, seamless)
        assert(seamless and not provider)
        assert(not shown or not shown.handoff, "A blocked feed must not cover the reader")
        opened = path
    end,
}
m["device/input"] = { group = { Back = { "Back" } } }
W, H, S = 1236, 1648, 2.75
m.device = {
    screen = {
        getWidth = function()
            return W
        end,
        getHeight = function()
            return H
        end,
        scaleBySize = function(_, n)
            return math.floor(n * S + 0.5)
        end,
    },
}
m["ui/font"] = {
    getFace = function(_, f, s)
        return { size = s * S }
    end,
}
bb = { TYPE_BB8 = 1, COLOR_BLACK = 0, COLOR_WHITE = 255, COLOR_DARK_GRAY = 60, COLOR_LIGHT_GRAY = 180 }
bb.paintRect = function(_, x, y, w, h)
    assert(x >= -1 and y >= -1 and x + w <= W + 1 and y + h <= H + 1 and h > 0 and w > 0)
end
bb.paintBorder = bb.paintRect
bb.getType = function()
    return 1
end
bb.new = function(w, h, kind)
    assert(w > 0 and h > 0 and kind == 1)
    local layer = { w = w, h = h }
    function layer:paintRect(x, y, width, height)
        assert(x >= 0 and y >= 0 and x + width <= self.w + 1 and y + height <= self.h + 1 and not self.freed)
    end
    function layer:fill() end
    function layer:free()
        assert(not self.freed)
        self.freed = true
    end
    return layer
end
function bb:blitFrom(src, x, y, sx, sy, w, h)
    assert(not src.freed and sy >= 0 and sy + h <= src.h and sx + w <= src.w)
    self:paintRect(x, y, w, h)
end
m["ffi/qrencode"] = {
    qrcode = function()
        return true, { { 1, -1 }, { -1, 1 } }
    end,
}
m["ffi/blitbuffer"] = bb
local Text = Widget:extend({})
function Text:getSize()
    return {
        w = self.width or math.min(self.max_width or W, #self.text * self.face.size * 0.51),
        h = self.height or self.face.size * 1.25,
    }
end
function Text:paintTo(b, x, y)
    local sz = self:getSize()
    b:paintRect(x, y, sz.w, sz.h)
end
function Text:free() end
m["ui/widget/textwidget"] = Text
m["ui/widget/textboxwidget"] = Text
m["ui/widget/iconwidget"] = Text
m.dispatcher = {
    registerAction = function(_, id, spec)
        assert(id == "substackapp_open" and spec.general)
    end,
}
-- Exercise the plugin's actual transport logic against a simulated TLS peer.
m["ssl.https"] = {
    TIMEOUT = 60,
    tcp = function(params)
        assert(params.verify == "peer" and params.cafile == "data/ca-bundle.crt")
        return function()
            local cert = {
                extensions = function()
                    return {
                        ["2.5.29.17"] = {
                            dNSName = names
                                or { "substack.com", "*.substack.com", "substackcdn.com", "*.substackcdn.com" },
                        },
                    }
                end,
            }
            return {
                connect = function()
                    return 1
                end,
                sock = {
                    getpeercertificate = function()
                        return cert
                    end,
                },
            }
        end
    end,
}
calls = 0
m["socket.http"] = {
    request = function(opts)
        assert(not opts.redirect)
        if opts.method ~= "GET" then
            assert(opts.method == "POST" or opts.method == "DELETE")

            local payload = opts.source()
            assert(#payload == tonumber(opts.headers["Content-Length"]) and not opts.source())
            if opts.url:match("^https://substack%.com/api/v1/%a+/%d+/reaction$") then
                assert(payload == (opts.method == "POST" and '{"reaction":"❤"}' or "{}"))
            elseif opts.url == "https://substack.com/api/v1/posts/saved" then
                assert(opts.method == "POST" and payload:match('^{"post_id":[1-9]%d*}$'))
                lastBookmark = decode_json(payload).post_id
            elseif opts.url == "https://substack.com/api/v1/restack" then
                assert(decode_json(payload).comment_id == 123)
            elseif opts.url == "https://substack.com/api/v1/comment/feed" then
                local doc = decode_json(payload)
                assert(doc.parent_id == 123 and doc.bodyJson.content[1].content[1].text == "test reply")
            else
                error("Unexpected write")
            end
        end
        local host = opts.url:match("^https://([^/]+)/")
        local accepted = opts.create():connect(host, 443)
        if not accepted then
            return nil, "certificate"
        end
        calls = calls + 1
        local status, data, location = respond(opts.url, opts.headers.Cookie, opts.method)
        if not opts.sink(data) then
            return nil, "size"
        end
        return 1, status, { location = location }
    end,
}
m["ui/widget/textviewer"] = Widget
-- Match KOReader's lazy list contract. Disposable images must be
-- released exactly once, including a loading frame replaced by a reply.
local Viewer = Widget:extend({ scale_factor = 0 })
function Viewer:init()
    if not self.image[1] then
        return
    end
    self._images_list = self.image
    self._images_list_cur = 1
    self.image = self._images_list[1]()
    self.main_frame, self.region = {}, {}
    self.title_bar = {
        setTitle = function(_, text)
            self.title = text
        end,
    }
    self.progress_bar = {
        setPercentage = function(_, percent)
            self.percent = percent
        end,
    }
end
function Viewer:update() end
function Viewer:switchToImageNum(i)
    if self._images_list.image_disposable then
        self.image:free()
    end
    self._images_list_cur = i
    self.image = self._images_list[i]()
    if not self.images_keep_pan_and_zoom then
        self.scale_factor = 0
    end
    self:update()
end
function Viewer:onShowNextImage()
    if self._images_list_cur < #self._images_list then
        self:switchToImageNum(self._images_list_cur + 1)
    end
end
function Viewer:onShowPrevImage()
    if self._images_list_cur > 1 then
        self:switchToImageNum(self._images_list_cur - 1)
    end
end
function Viewer:onSwipe(_, ges)
    self.panned = ges.direction
    return true
end
function Viewer:onCloseWidget()
    if self._images_list then
        assert(self.main_frame.dimen)
        if self._images_list.image_disposable then
            self.image:free()
        end
    end
end
m["ui/widget/imageviewer"] = Viewer
m.ltn12 = {
    source = {
        string = function(payload)
            return function()
                local result = payload
                payload = nil
                return result
            end
        end,
    },
}
