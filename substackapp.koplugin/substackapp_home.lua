-- Only persist display metadata. Home is ranked, so retain first occurrence.
local Native = require("substackapp_native")
local Media = require("substackapp_media")
local Home = {}

local function asTable(value)
    if type(value) == "table" then
        return value
    end
end

local function social(p, v)
    p.likes = tonumber(v.reaction_count or (asTable(v.reactions) or {})["❤"]) or 0
    p.replies = tonumber(v.comment_count or v.descendants_count or v.children_count) or 0
    p.restacked = v.restacked == true
    p.restacks = tonumber(v.restacks) or 0
    p.reaction_known = v.reaction ~= nil or v.reacted ~= nil
    p.liked = v.reaction == "❤" or v.reaction == "❤️" or v.reacted == true
    return p
end

function Home.decorate(p, v)
    local author = asTable((asTable(v.publishedBylines) or {})[1]) or {}
    p.avatar = Media.url(author.photo_url, 96)
    if not v.cover_image_is_explicit then
        local cover = Media.url(v.cover_image, 900)
        if cover then
            p.photos = { cover }
        end
    end
    return social(p, v)
end

local function note(c)
    if not c or c.deleted or c.post_id or c.ancestor_path and c.ancestor_path ~= "" then
        return
    end
    local id = tostring(c.id or "")
    if not id:match("^%d+$") then
        return
    end
    local body = type(c.body) == "string" and c.body or ""
    local photos, ratio = {}
    for _, a in ipairs(asTable(c.attachments) or {}) do
        if type(a) == "table" and a.type == "image" and not a.explicit then
            local src = Media.url(a.imageUrl or a.image_url, 900)
            if src and #photos < 12 then
                photos[#photos + 1] = src
                if #photos == 1 and tonumber(a.imageWidth) and tonumber(a.imageWidth) > 0 then
                    ratio = (tonumber(a.imageHeight) or tonumber(a.imageWidth)) / tonumber(a.imageWidth)
                end
            end
        end
    end
    if not body:find("%S") and #photos == 0 then
        return
    end
    local pub = asTable(c.user_primary_publication) or {}
    local name = c.name or c.handle or pub.name or "Substack"
    local handle = type(c.handle) == "string" and c.handle:match("^[%w_%-]+$")
    return social({
        id = "note_" .. id,
        download_key = "note_" .. id,
        note_id = id,
        title = "Note by " .. name,
        note = body,
        byline = name,
        post_date = c.date,
        canonical_url = "https://substack.com/" .. (handle and "@" .. handle .. "/" or "") .. "note/c-" .. id,
        photos = photos,
        ratio = ratio,
        avatar = Media.url(c.photo_url, 96),
        publication = { name = pub.name or name, subdomain = pub.subdomain, id = pub.id },
    }, c)
end

local function article(item)
    local comment = asTable(item.comment) or {}
    local post = asTable(item.post)
        or asTable(item.restacked_post)
        or asTable(comment.post)
        or (item.type == "post" and item)
    if not post then
        for _, attachment in ipairs(asTable(comment.attachments) or {}) do
            post = asTable(attachment.post)
            if post then
                break
            end
        end
    end
    if not post or type(post.title) ~= "string" or not post.title:find("%S") then
        return
    end
    if post.type == "note" or post.type == "thread" or post.type == "chat" then
        return
    end
    if (post.type == "podcast" or post.type == "video") and not post.body_html then
        return
    end
    local pub = asTable(post.publication) or asTable(item.publication) or {}
    local url = post.canonical_url or post.url
    local domain = pub.subdomain
        or (type(url) == "string" and url:match("^https://([%w%-]+)%.substack%.com/") or nil)
    return Home.decorate({
        id = post.id,
        slug = post.slug,
        publication_id = post.publication_id or pub.id,
        title = post.title,
        subtitle = post.subtitle or post.description,
        byline = post.publishedBylines and post.publishedBylines[1] and post.publishedBylines[1].name,
        wordcount = tonumber(post.wordcount),
        post_date = post.post_date,
        canonical_url = url,
        language = post.language,
        publication = { name = pub.name, subdomain = domain, id = pub.id },
    }, post)
end

function Home.fetch(api, cursor, existing, articlesOnly)
    local posts, seen, visited = {}, {}, {}
    for _, post in ipairs(existing or {}) do
        seen[Native.key(post)] = true
    end
    for _ = 1, 3 do
        visited[cursor or ""] = true
        local data, err = api:getHome(cursor)
        if not data or not asTable(data.items) then
            return nil, err or "format"
        end
        for _, item in ipairs(data.items) do
            local p = asTable(item) and ((not articlesOnly and note(asTable(item.comment))) or article(item))
            local key = p and Native.key(p)
            if key and not seen[key] then
                seen[key] = true
                posts[#posts + 1] = p
            end
        end
        cursor = data.nextCursor or data.next_cursor
        if type(cursor) ~= "string" or #cursor > 2048 or visited[cursor] or cursor == "" then
            cursor = nil
            break
        end
        if #posts >= 6 then
            break
        end
    end
    return { posts = posts, cursor = cursor, mixed = not articlesOnly }
end

return Home
