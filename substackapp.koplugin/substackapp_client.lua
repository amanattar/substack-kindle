-- Network transport for the unofficial Substack API. Never log headers, URLs
-- or response bodies. Limit each response before buffering it on an e-reader.
local http = require("socket.http")
local https = require("ssl.https")
local Utils = require("substackapp_utils")
local Client = {}
Client.__index = Client

function Client:new(value)
    local sid = type(value) == "string" and value:gsub("^substack%.sid=", "") or ""
    if sid == "" or #sid > 8192 or sid:find('[%c%s;,"\\]') or sid:find("=[^=]") then
        sid = nil
    end
    return setmetatable({ sid = sid }, self)
end

-- LuaSec verifies the trust chain with KOReader's CA bundle. Also verify the
-- requested DNS name before LuaSocket can send the HTTP request and headers.
local function matches(cert, host)
    local san = cert and cert:extensions()["2.5.29.17"]
    local suffix = host:match("^[^.]+%.([^.]+%..+)$")
    for _, dns in ipairs(san and san.dNSName or {}) do
        dns = dns:lower()
        if dns == host or (suffix and dns == "*." .. suffix) then
            return true
        end
    end
    return false
end

local function tls(expected)
    return function()
        local c = https.tcp({
            verify = "peer",
            cafile = "data/ca-bundle.crt",
            options = { "all", "no_sslv2", "no_sslv3", "no_tlsv1", "no_tlsv1_1" },
        })()
        local handshake = c.connect
        function c:connect(host, port)
            if host ~= expected or tonumber(port) ~= 443 then
                return nil, "Unexpected destination"
            end
            local ok, err = handshake(self, host, port)
            if not ok then
                return nil, err
            end
            if not matches(self.sock:getpeercertificate(), expected) then
                return nil, "Certificate mismatch"
            end
            return 1
        end
        return c
    end
end

local function parse(url, api)
    if type(url) ~= "string" or #url > 8192 or url:find("[%c%s\\]") then
        return
    end
    local host, path = url:match("^https://([a-z0-9.%-]+)(/.*)$")
    if not host then
        return
    end
    local substack = host == "substack.com" or host:match("^[a-z0-9%-]+%.substack%.com$")
    if api then
        if substack and path:match("^/api/v1/") then
            return host
        end
    elseif
        substack
        or host == "substackcdn.com"
        or host:match("^[a-z0-9%-]+%.substackcdn%.com$")
        or host == "substack-post-media.s3.amazonaws.com"
    then
        return host
    end
end

local function get(url, host, headers, limit, method, payload)
    local chunks, length = {}, 0
    local function sink(chunk)
        if chunk then
            length = length + #chunk
            if length > limit then
                return nil, "Response too large"
            end
            chunks[#chunks + 1] = chunk
        end
        return 1
    end
    local old = https.TIMEOUT
    https.TIMEOUT = 10
    local ok, res, code, response = pcall(http.request, {
        url = url,
        headers = headers,
        redirect = false,
        method = method or "GET",
        source = payload and require("ltn12").source.string(payload),
        create = tls(host),
        sink = sink,
    })
    https.TIMEOUT = old
    if length > limit then
        return nil, "size"
    end
    if not ok or not res then
        return nil, "connection"
    end
    if method then
        if code ~= 200 and code ~= 201 and code ~= 204 then
            return nil, code
        end
        local body = table.concat(chunks)
        if not body:find("%S") then
            return true
        end
        local valid, status = pcall(Utils.decodeJSON, body)
        if
            valid
            and (
                status == true
                or type(status) == "table"
                    and not status.error
                    and not status.errors
                    and status.success ~= false
            )
        then
            return true
        end
        return nil, "format"
    end
    if code == 200 then
        return table.concat(chunks)
    end
    return nil, code, response and response.location
end

-- Writes are limited to fixed Substack actions. Never follow redirects,
-- retry, or use a destination supplied by a feed entry.
local function write(self, host, path, body, method)
    if http.PROXY then
        return nil, "proxy"
    end
    if not self.sid then
        return nil, "session"
    end
    local url = "https://" .. host .. "/api/v1/" .. path
    return get(url, host, {
        Cookie = "substack.sid=" .. self.sid,
        ["Content-Type"] = "application/json",
        ["Content-Length"] = tostring(#body),
        ["Accept-Encoding"] = "identity",
        Origin = "https://substack.com",
        Accept = "application/json",
        ["User-Agent"] = "KOReader/SubstackNative",
    }, 512 * 1024, method or "POST", body)
end

function Client:bookmark(id)
    if type(id) ~= "string" or not id:match("^[1-9]%d*$") or #id > 16 then
        return nil, "destination"
    end
    return write(self, "substack.com", "posts/saved", '{"post_id":' .. id .. "}")
end

function Client:heart(id, note, liked)
    if not tostring(id):match("^%d+$") or type(liked) ~= "boolean" then
        return nil, "destination"
    end
    return write(
        self,
        "substack.com",
        (note and "comment/" or "post/") .. id .. "/reaction",
        liked and '{"reaction":"❤"}' or "{}",
        liked and "POST" or "DELETE"
    )
end

function Client:restack(id, note)
    if not tostring(id):match("^%d+$") then
        return nil, "destination"
    end
    return write(self, "substack.com", "restack", (note and '{"comment_id":' or '{"post_id":') .. id .. "}")
end

function Client:publish(text, id, note, subdomain)
    if type(text) ~= "string" or not text:find("%S") or #text > 8000 then
        return nil, "format"
    end
    if id and not tostring(id):match("^%d+$") then
        return nil, "destination"
    end
    local json = require("json")
    if id and not note then
        if type(subdomain) ~= "string" or not subdomain:match("^[a-z0-9%-]+$") then
            return nil, "destination"
        end
        return write(
            self,
            subdomain .. ".substack.com",
            "post/" .. id .. "/comment",
            json.encode({ body = text })
        )
    end
    local paragraphs = {}
    for line in text:gmatch("[^\r\n]+") do
        paragraphs[#paragraphs + 1] = { type = "paragraph", content = { { type = "text", text = line } } }
    end
    return write(
        self,
        "substack.com",
        "comment/feed",
        json.encode({
            bodyJson = { type = "doc", content = paragraphs },
            parent_id = tonumber(id),
        })
    )
end

function Client:fetch(url, api)
    if http.PROXY then
        return nil, "proxy"
    end
    local headers = { ["User-Agent"] = "KOReader/SubstackNative", ["Accept-Encoding"] = "identity" }
    if api then
        if not self.sid then
            return nil, "session"
        end
        headers.Cookie = "substack.sid=" .. self.sid
        headers.Accept = "application/json"
        if url:find("/api/v1/reader/feed?", 1, true) or url:find("inboxType=saved", 1, true) then
            headers["Cache-Control"] = "no-cache"
        end
    end
    -- Authenticated requests never follow redirects. Artwork has its own
    -- allowlist, gets a fresh header table and never receives the session.
    for _ = 1, 4 do
        local host = parse(url, api)
        if not host then
            return nil, "destination"
        end
        local body, err, location = get(url, host, headers, api and 6 * 1024 * 1024 or 2 * 1024 * 1024)
        if body then
            return body
        end
        if
            api
            or not location
            or not ({ [301] = true, [302] = true, [303] = true, [307] = true, [308] = true })[err]
        then
            return nil, err
        end
        if location:match("^/[^/]") then
            location = "https://" .. host .. location
        end
        url = location
    end
    return nil, "redirect"
end

function Client:request(path)
    if path:sub(1, 1) == "/" then
        path = "https://substack.com/api/v1" .. path
    end
    local data, err = self:fetch(path, true)
    if not data then
        return nil, err
    end
    local ok, parsed = pcall(Utils.decodeJSON, data)
    if ok and type(parsed) == "table" and not parsed.error then
        return parsed
    end
    return nil, "format"
end

return Client
