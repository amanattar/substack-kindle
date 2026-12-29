-- One network worker at a time. Children only return data through a pipe.
-- All widget changes and durable writes happen in the parent.
local UI = require("ui/uimanager")
local ffi = require("ffi/util")
local supported, codec = pcall(require, "string.buffer")
local Jobs = { queue = {} }
local pump

local function run(job)
    local ok, data, err = pcall(job.work)
    if not ok then
        return { err = "format" }
    end
    return { data = data, err = err }
end

local function finish(job, result)
    Jobs.active = nil
    if not job.cancelled then
        job.done(result.data, result.err)
    end
    pump()
end

pump = function()
    if Jobs.active then
        return
    end
    local job = table.remove(Jobs.queue, 1)
    if not job then
        return
    end
    Jobs.active = job
    if not (supported and ffi.runInSubProcess and UI.scheduleIn) then
        return finish(job, run(job))
    end
    local pid, fd = ffi.runInSubProcess(function(_, writer)
        local ok, bytes = pcall(codec.encode, run(job))
        ffi.writeToFD(writer, ok and bytes or codec.encode({ err = "worker" }), true)
    end, true)
    if not pid then
        return finish(job, { err = "worker" })
    end
    job.pid = pid
    local result
    local function poll()
        local done = ffi.isSubProcessDone(pid)
        -- Drain as soon as output starts, even for bodies bigger than the pipe.
        if fd and (done or ffi.getNonBlockingReadSize(fd) ~= 0) then
            local bytes = ffi.readAllFromFD(fd)
            fd = nil
            local ok, value = pcall(codec.decode, bytes)
            if ok and type(value) == "table" then
                result = value
            end
        end
        if done then
            finish(job, result or { err = "worker" })
        else
            UI:scheduleIn(0.08, poll)
        end
    end
    UI:scheduleIn(0.05, poll)
end

function Jobs.cancel(job)
    if not job or job.cancelled then
        return
    end
    job.cancelled = true
    if Jobs.active == job and job.pid then
        ffi.terminateSubProcess(job.pid)
    else
        for i, entry in ipairs(Jobs.queue) do
            if entry == job then
                table.remove(Jobs.queue, i)
                break
            end
        end
    end
end

function Jobs.submit(job)
    table.insert(Jobs.queue, job.priority and 1 or #Jobs.queue + 1, job)
    pump()
end
return Jobs
