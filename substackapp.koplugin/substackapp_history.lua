-- KOReader adds history before ReaderReady, then on close updates hist[1]
-- unconditionally. Skip both operations for our transient file. Removing
-- it afterwards alone can evict an unrelated book from a full history.
local History = {}

function History.attach(ui, path)
    local history = require("readhistory")
    local add = history.addItem
    local update = history.updateLastBookTime
    local active = true
    local function readingArticle()
        return active and ui.document and ui.document.file == path
    end
    local function addItem(self, file, ...)
        if file == path and readingArticle() then
            return
        end
        return add(self, file, ...)
    end
    local function updateTime(self, ...)
        if readingArticle() then
            return
        end
        return update(self, ...)
    end
    history.addItem = addItem
    history.updateLastBookTime = updateTime
    return function()
        active = false
        -- Leave any later ZenOS or other plugin hooks intact.
        if history.addItem == addItem then
            history.addItem = add
        end
        if history.updateLastBookTime == updateTime then
            history.updateLastBookTime = update
        end
    end
end

return History
