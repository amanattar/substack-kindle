local Jobs = require("substackapp_jobs")
local Utils = require("substackapp_utils")
local UI = require("ui/uimanager")
local _ = require("gettext")
local Social = {}
local Confirm = require("ui/widget/confirmbox")
local Input = require("ui/widget/inputdialog")
local Info = require("ui/widget/infomessage")
local function notify(text)
    UI:show(Info:new({ modal = true, text = text, timeout = 4 }))
end

function Social.link(p)
    if p.note_id then
        return p.canonical_url
    end
    if tostring(p.id):match("^%d+$") then
        return "https://substack.com/home/post/p-" .. p.id
    end
end

function Social.reaction(owner, feed, row, message)
    local p = row.post
    local id = p.note_id or p.id
    if row.reacting then
        return
    end
    if not owner:online() then
        return message(_("Connect to Substack to change your like."))
    end
    local liked, api = not p.liked, owner.api
    row.reacting = true
    feed:refreshRow(row)
    Jobs.submit({
        priority = true,
        work = function()
            return api.client:heart(id, p.note_id ~= nil, liked)
        end,
        done = function(ok, err)
            row.reacting = nil
            if ok then
                p.liked = liked
                p.likes = math.max(0, (p.likes or 0) + (liked and 1 or -1))
                if not feed.closed and feed.mode == "home" and feed.posts and not feed.pub then
                    for _, current in ipairs(feed.posts) do
                        if current == p then
                            Utils.saveJSON(
                                owner.cache.home,
                                {
                                    posts = feed.posts,
                                    cursor = feed.cursor,
                                    mixed = not owner.settings.articles_only,
                                }
                            )
                            break
                        end
                    end
                end
            elseif not feed.closed then
                message(
                    err == 401 and _("Reconnect to Substack to like posts.")
                        or _("Substack did not confirm the change. Refresh to check.")
                )
            end
            feed:refreshRow(row)
        end,
    })
end

-- Require a separate confirmation for any public action. There is no
-- automatic retry, including if the response is lost after submitting.
local function submit(owner, feed, text, label, work, success)
    if feed.posting then
        return notify(_("A post is already being sent."))
    end
    UI:show(Confirm:new({
        modal = true,
        text = text,
        ok_text = label,
        ok_callback = function()
            if feed.closed or feed.posting or not owner:online() then
                return notify(_("Connect to Substack first."))
            end
            feed.posting = true
            Jobs.submit({
                priority = true,
                work = work,
                done = function(ok)
                    feed.posting = nil
                    if not ok then
                        return notify(
                            _("No confirmation from Substack. Check on your phone before trying again.")
                        )
                    end
                    success()
                end,
            })
        end,
    }))
end

function Social.restack(owner, feed, row)
    local p, api = row.post, owner.api
    if p.restacked then
        return notify(_("Already restacked."))
    end
    if not owner:online() then
        return owner:qr(_("Restack on your phone"), Social.link(p))
    end
    submit(owner, feed, _("Restack publicly on Substack?") .. "\n\n" .. row.title, _("Restack"), function()
        return api.client:restack(p.note_id or p.id, p.note_id ~= nil)
    end, function()
        p.restacked = true
        p.restacks = (p.restacks or 0) + 1
        row.revision = (row.revision or 0) + 1
        feed:refreshRow(row)
        notify(_("Restacked on Substack."))
    end)
end

function Social.compose(owner, feed, row)
    if not owner:online() then
        return notify(_("Connect to Substack first."))
    end
    local api, p = owner.api, row and row.post
    local input
    local function review()
        local text = input:getInputValue()
        if not text:find("%S") or #text > 8000 then
            return notify(_("Enter a short message."))
        end
        local prompt = row and _("Post a public reply to ") .. row.title .. "?"
            or _("Publish this public Note on Substack?")
        submit(
            owner,
            feed,
            prompt
                .. "\n\n"
                .. (#text > 240 and text:sub(1, 240):gsub("[\194-\244][\128-\191]*$", "") .. "…" or text),
            row and _("Reply") or _("Publish"),
            function()
                return api.client:publish(
                    text,
                    p and (p.note_id or p.id),
                    p and p.note_id ~= nil,
                    row and row.subdomain
                )
            end,
            function()
                UI:close(input)
                if row then
                    p.replies = (p.replies or 0) + 1
                    row.revision = (row.revision or 0) + 1
                    feed:refreshRow(row)
                end
                notify(row and _("Reply posted.") or _("Note published."))
            end
        )
    end
    input = Input:new({
        modal = true,
        title = row and _("Write a reply") or _("Write a Note"),
        input = "",
        multiline = true,
        buttons = {
            { {
                text = _("Cancel"),
                callback = function()
                    UI:close(input)
                end,
            }, {
                text = _("Review"),
                callback = review,
            } },
        },
    })
    UI:show(input)
    input:onShowKeyboard()
end

local function replies(api, p, subdomain)
    local id = tostring(p.note_id or p.id)
    if not id:match("^%d+$") then
        return
    end
    local path
    if p.note_id then
        path = "/reader/comment/" .. id .. "/replies"
    elseif type(subdomain) == "string" and subdomain:match("^[%w%-]+$") then
        path = "https://" .. subdomain .. ".substack.com/api/v1/post/" .. id .. "/comments?all_comments=false"
    else
        return
    end
    local data = api.client:request(path)
    if not data or not (data.commentBranches or data.comments) then
        return
    end
    local lines = {}
    local function add(c, prefix)
        if c and not c.deleted and type(c.body) == "string" and c.body:find("%S") and #lines < 80 then
            lines[#lines + 1] = prefix .. (c.name or c.handle or _("Reader")) .. "\n" .. c.body
        end
    end
    for _, item in ipairs(data.commentBranches or data.comments) do
        add(item.comment or item, "")
        for _, child in ipairs(item.descendantComments or item.children or {}) do
            add(child.comment or child, "↳ ")
        end
    end
    return #lines > 0 and table.concat(lines, "\n\n") or _("No replies yet.")
end

function Social.comments(owner, feed, row)
    if feed.threadJob then
        return
    end
    local p, api = row.post, owner.api
    local function phone()
        owner:qr(_("Reply in Substack on your phone"), Social.link(p))
    end
    if not owner:online() then
        return phone()
    end
    local job = { priority = true }
    feed.threadJob = job
    row.thread = true
    feed:refreshRow(row)
    job.work = function()
        return replies(api, p, row.subdomain)
    end
    job.done = function(text)
        row.thread, feed.threadJob = nil, nil
        if feed.closed or not feed.visible[row] then
            return
        end
        feed:refreshRow(row)
        if not text then
            return phone()
        end
        UI:show(require("ui/widget/textviewer"):new({
            modal = true,
            title = _("Replies"),
            text = text,
            add_default_buttons = true,
            buttons_table = {
                {
                    {
                        text = _("Reply"),
                        callback = function()
                            Social.compose(owner, feed, row)
                        end,
                    },
                    { text = _("Open on phone"), callback = phone },
                },
            },
        }))
    end
    Jobs.submit(job)
end
return Social
