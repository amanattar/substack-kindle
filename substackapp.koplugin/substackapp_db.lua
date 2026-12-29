-- Same tables as anserina's v1.0.3. Store a post and its pictures together,
-- so a failed download can't leave a collection of orphaned images.
local SQ3 = require("lua-ljsqlite3/init")
local JSON = require("json")
local Utils = require("substackapp_utils")
local DB = {}
DB.__index = DB

local function use(self, fn)
    local conn = SQ3.open(self.path)
    local ok, result = pcall(fn, conn)
    conn:close()
    if not ok then
        error(result)
    end
    return result
end

local function write(conn, sql, ...)
    local stmt = conn:prepare(sql)
    stmt:bind(...):step()
    stmt:close()
end

function DB:new(path)
    local db = setmetatable({ path = path }, self)
    use(db, function(conn)
        conn:exec([[CREATE TABLE IF NOT EXISTS posts (
            id TEXT PRIMARY KEY, title TEXT, publication TEXT, subdomain TEXT,
            html_content TEXT, metadata TEXT, cached_at INTEGER);]])
        conn:exec([[CREATE TABLE IF NOT EXISTS images (
            url_hash TEXT PRIMARY KEY, post_id TEXT, data BLOB, extension TEXT,
            FOREIGN KEY(post_id) REFERENCES posts(id) ON DELETE CASCADE);]])
        conn:exec([[CREATE TABLE IF NOT EXISTS pending_bookmarks (
            scope TEXT, id TEXT, PRIMARY KEY(scope,id));]])
        conn:exec("CREATE INDEX IF NOT EXISTS substackapp_images_post ON images(post_id);")
    end)
    -- Keep disposable thumbnails separate from the saved reading library.
    db.previews = { path = path .. ".previews" }
    local ok = pcall(use, db.previews, function(conn)
        conn:exec("CREATE TABLE IF NOT EXISTS previews (url TEXT PRIMARY KEY, data BLOB NOT NULL);")
    end)
    if not ok then
        db.previews = nil
    end
    return db
end

function DB:preview(key)
    if not self.previews then
        return
    end
    return use(self.previews, function(conn)
        local stmt = conn:prepare("SELECT data FROM previews WHERE url=?")
        local row = stmt:bind(key):step()
        stmt:close()
        return row and row[1]
    end)
end

function DB:storePreview(key, bytes)
    if not self.previews or #bytes > 384 * 1024 then
        return
    end
    use(self.previews, function(conn)
        conn:exec("BEGIN IMMEDIATE;")
        write(conn, "INSERT OR REPLACE INTO previews (url,data) VALUES (?,?)", key, bytes)
        conn:exec([[DELETE FROM previews WHERE rowid IN
            (SELECT rowid FROM previews ORDER BY rowid DESC LIMIT -1 OFFSET 48);]])
        conn:exec("COMMIT;")
    end)
end

function DB:clearPreviews()
    if self.previews then
        use(self.previews, function(conn)
            conn:exec("DELETE FROM previews;")
        end)
    end
end

local function queue(conn, scope, id)
    write(conn, "INSERT OR IGNORE INTO pending_bookmarks(scope,id) VALUES (?,?)", scope, id)
end

function DB:queueBookmark(scope, id)
    use(self, function(conn)
        queue(conn, scope, id)
    end)
end

function DB:pendingBookmarks(scope)
    return use(self, function(conn)
        local pending = {}
        local stmt = conn:prepare([[SELECT p.id,p.title,p.publication,p.subdomain
            FROM pending_bookmarks b JOIN posts p ON p.id=b.id WHERE b.scope=?]])
        for row in stmt:bind(scope):rows() do
            pending[row[1]] =
                { id = row[1], title = row[2], publication = { name = row[3], subdomain = row[4] } }
        end
        stmt:close()
        return pending
    end)
end

function DB:confirmBookmark(scope, id)
    use(self, function(conn)
        write(conn, "DELETE FROM pending_bookmarks WHERE scope=? AND id=?", scope, id)
    end)
end

function DB:savePost(record, pictures, scope)
    local metadata = JSON.encode(record.metadata)
    use(self, function(conn)
        conn:exec("BEGIN IMMEDIATE;")
        write(conn, "DELETE FROM images WHERE post_id = ?", record.id)
        write(
            conn,
            [[INSERT OR REPLACE INTO posts
            (id,title,publication,subdomain,html_content,metadata,cached_at)
            VALUES (?,?,?,?,?,?,?)]],
            record.id,
            record.title,
            record.publication,
            record.subdomain,
            record.html_content,
            metadata,
            os.time()
        )
        -- A power loss cannot separate an offline save from its sync request.
        if scope then
            queue(conn, scope, record.id)
        end
        for _, img in ipairs(pictures) do
            write(
                conn,
                [[INSERT OR REPLACE INTO images (url_hash,post_id,data,extension)
                VALUES (?,?,?,?)]],
                img.url_hash,
                record.id,
                img.data,
                img.extension
            )
        end
        conn:exec("COMMIT;")
    end)
end

function DB:getPost(id)
    return use(self, function(conn)
        local stmt =
            conn:prepare("SELECT title,publication,subdomain,html_content,metadata FROM posts WHERE id=?")
        local row = stmt:bind(id):step()
        stmt:close()
        if not row then
            return
        end
        local ok, meta = pcall(Utils.decodeJSON, row[5] or "")
        return {
            id = id,
            title = row[1],
            publication = row[2],
            subdomain = row[3],
            html_content = row[4],
            metadata = ok and meta or {},
        }
    end)
end

function DB:getImagesForPost(id)
    return use(self, function(conn)
        local stmt = conn:prepare("SELECT url_hash, data, extension FROM images WHERE post_id=?")
        local images = {}
        for row in stmt:bind(id):rows() do
            images[#images + 1] = { url_hash = row[1], data = row[2], extension = row[3] }
        end
        stmt:close()
        return images
    end)
end

function DB:list(withExcerpts)
    return use(self, function(conn)
        local posts = {}
        -- Saved Notes can have identical titles. Only read a small excerpt
        -- for that tab, never the article body or any image blobs.
        local excerpt = withExcerpts
                and ", CASE WHEN substr(id,1,5)='note_' THEN substr(html_content,1,240) END"
            or ""
        local stmt = conn:prepare(
            "SELECT id,title,publication,subdomain,cached_at"
                .. excerpt
                .. " FROM posts ORDER BY cached_at DESC,id DESC"
        )
        for row in stmt:rows() do
            posts[#posts + 1] = {
                id = row[1],
                title = row[2],
                publication = row[3],
                subdomain = row[4],
                time = row[5],
                excerpt = row[6],
            }
        end
        stmt:close()
        return posts
    end)
end

function DB:removePost(id)
    use(self, function(conn)
        conn:exec("BEGIN IMMEDIATE;")
        write(conn, "DELETE FROM images WHERE post_id=?", id)
        write(conn, "DELETE FROM pending_bookmarks WHERE id=?", id)
        write(conn, "DELETE FROM posts WHERE id=?", id)
        conn:exec("COMMIT;")
    end)
end

function DB:clearCache()
    use(self, function(conn)
        conn:exec(
            "BEGIN IMMEDIATE; DELETE FROM pending_bookmarks; DELETE FROM images; DELETE FROM posts; COMMIT;"
        )
        conn:exec("VACUUM;")
    end)
end
return DB
