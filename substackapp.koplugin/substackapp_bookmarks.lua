-- Account bookmarks contain only list metadata. Only an explicit save creates
-- an offline article or a pending write. Refresh never deletes downloads.
local Utils = require("substackapp_utils")
local Jobs = require("substackapp_jobs")
local Bookmarks = {}
Bookmarks.__index = Bookmarks
local sending = {}

local function index(posts)
    local result = {}
    for _, post in ipairs(posts) do
        if type(post) == "table" and tostring(post.id):match("^%d+$") then
            result[tostring(post.id)] = post
        end
    end
    return result
end

function Bookmarks:new(api, db, file)
    local obj = setmetatable({ api = api, db = db, file = file, posts = {}, known = {}, pending = {} }, self)
    if api:hasSession() then
        -- Never replay offline writes under a replacement sign-in.
        obj.scope = require("ffi/sha2").sha256("Substack App bookmarks/" .. api.client.sid)
        obj:reload()
    end
    return obj
end

function Bookmarks:reload()
    if not self.scope then
        return
    end
    local data = Utils.readJSON(self.file)
    self.posts = type(data) == "table" and data.scope == self.scope and type(data.posts) == "table" and data.posts
        or {}
    self.known = index(self.posts)
    self.pending = self.db:pendingBookmarks(self.scope)
end

function Bookmarks:target(id)
    if self.scope and id:match("^[1-9]%d*$") and #id <= 16 and not self.known[id] then
        return self.scope
    end
end

-- Compact each page before requesting another. A bad page must not overwrite
-- the previous complete list or trigger a second write for a missed bookmark.
function Bookmarks:fetch(compact)
    local posts, seen, visited, cursor = {}, {}, {}
    for page = 1, 50 do
        local data, err = self.api:getSaved(cursor)
        if not data or type(data.posts) ~= "table" or data.errors then
            return nil, err or "format"
        end
        local batch = compact(data)
        local pubs, dates = {}, {}
        for _, pub in ipairs(batch.publications) do
            pubs[tostring(pub.id)] = pub
        end
        for _, item in ipairs(batch.inboxItems) do
            dates[tostring(item.post_id)] = item.saved_at
        end
        for _, item in ipairs(data.savedPosts or {}) do
            dates[tostring(item.post_id)] = item.created_at or dates[tostring(item.post_id)]
        end
        for _, post in ipairs(batch.posts) do
            local id = tostring(post.id)
            if not id:match("^%d+$") then
                return nil, "format"
            end
            if not seen[id] then
                seen[id] = true
                post.publication = post.publication or pubs[tostring(post.publication_id)]
                post.saved_at = dates[id]
                posts[#posts + 1] = post
            end
        end
        if not data.more then
            return posts
        end
        cursor = data.cursor
        if type(cursor) ~= "string" or cursor == "" or visited[cursor] then
            return nil, "format"
        end
        visited[cursor] = true
    end
    return nil, "size"
end

function Bookmarks:replace(posts)
    local known = index(posts)
    if not Utils.saveJSON(self.file, { scope = self.scope, posts = posts }) then
        return false
    end
    self.posts, self.known = posts, known
    self.pending = self.db:pendingBookmarks(self.scope)
    for id in pairs(self.pending) do
        if known[id] then
            self.db:confirmBookmark(self.scope, id)
            self.pending[id] = nil
        end
    end
    return true
end

-- Jobs are serialized. Re-read state before each write so a preceding
-- refresh or another reader instance can satisfy the request first.
function Bookmarks:send(id, changed)
    local key = self.scope .. "/" .. id
    if sending[key] or not self.pending[id] then
        return
    end
    local post = self.pending[id]
    sending[key] = true
    Jobs.submit({
        work = function()
            local data = Utils.readJSON(self.file)
            if
                type(data) == "table"
                and data.scope == self.scope
                and type(data.posts) == "table"
                and index(data.posts)[id]
            then
                return true
            end
            return self.api.client:bookmark(id)
        end,
        done = function(ok, err)
            sending[key] = nil
            local success = pcall(function()
                self:reload()
                if ok then
                    self.db:confirmBookmark(self.scope, id)
                    self.pending[id] = nil
                    if not self.known[id] then
                        table.insert(self.posts, 1, post)
                        self.known[id] = post
                        assert(Utils.saveJSON(self.file, { scope = self.scope, posts = self.posts }))
                    end
                end
            end)
            changed(ok and success, err)
        end,
    })
end
return Bookmarks
