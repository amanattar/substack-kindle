-- Run with LuaJIT on macOS/Linux. Real child processes, pipes and binary codec,
-- with the small subset of KOReader's UI scheduler and ffi/util used by Jobs.
local ffi = require("ffi")
local C = ffi.C
ffi.cdef([[
int pipe(int fds[2]); int fork(void); int close(int fd); void _exit(int code);
int waitpid(int pid, int *status, int flags); int kill(int pid, int signal);
int usleep(unsigned int usecs); long write(int fd, const void *buf, size_t len);
long read(int fd, void *buf, size_t len); int poll(void *fds, unsigned long n, int timeout);
]])
local pending = {}
package.loaded["ui/uimanager"] = {
    scheduleIn = function(_, _, fn)
        pending[#pending + 1] = fn
    end,
}
package.loaded["ffi/util"] = {
    runInSubProcess = function(task)
        local fds = ffi.new("int[2]")
        assert(C.pipe(fds) == 0)
        local pid = C.fork()
        assert(pid >= 0)
        if pid == 0 then
            C.close(fds[0])
            local ok = pcall(task, 0, fds[1])
            C._exit(ok and 0 or 1)
        end
        C.close(fds[1])
        return pid, fds[0]
    end,
    getNonBlockingReadSize = function(fd)
        local pollfd = ffi.new("struct {int fd; short events; short revents;}[1]")
        pollfd[0].fd, pollfd[0].events = fd, 1
        return C.poll(pollfd, 1, 0)
    end,
    isSubProcessDone = function(pid)
        return C.waitpid(pid, nil, 1) ~= 0
    end,
    terminateSubProcess = function(pid)
        C.kill(pid, 9)
    end,
    writeToFD = function(fd, data)
        assert(C.write(fd, data, #data) == #data)
        C.close(fd)
    end,
    readAllFromFD = function(fd)
        local buf, chunks = ffi.new("char[8192]"), {}
        while true do
            local n = C.read(fd, buf, 8192)
            if n <= 0 then
                break
            end
            chunks[#chunks + 1] = ffi.string(buf, n)
        end
        C.close(fd)
        return table.concat(chunks)
    end,
}
package.path = "substackapp.koplugin/?.lua;" .. package.path
local Jobs = require("substackapp_jobs")
local order = {}
local function finish(v, err)
    order[#order + 1] = v or err
end
local slow = {
    work = function()
        C.usleep(1000000)
        return "stale"
    end,
    done = finish,
}
Jobs.submit(slow)
Jobs.submit({
    work = function()
        error("unavailable")
    end,
    done = finish,
})
-- LuaJSON's normal mode represents JSON null as a function. Reproduce the
-- device behavior with a callable decoder and verify the queue recovers.
local null = function() end
package.loaded.json = {
    decode = setmetatable({ simple = {} }, {
        __call = function(self, text, mode)
            assert(text == '{"title":"Story","subtitle":null}')
            local post = { title = "Story", subtitle = null }
            if mode == self.simple then
                post.subtitle = nil
            end
            return post
        end,
    }),
}
local Utils = require("substackapp_utils")
Jobs.submit({
    work = function()
        return { unsupported = null }
    end,
    done = finish,
})
Jobs.submit({
    work = function()
        return Utils.decodeJSON('{"title":"Story","subtitle":null}')
    end,
    done = finish,
})
local bytes = ("abc\0\255"):rep(100000)
Jobs.submit({
    priority = true,
    work = function()
        return { picture = bytes }
    end,
    done = finish,
})
assert(#order == 0)
Jobs.cancel(slow)
for _ = 1, 2000 do
    if #pending == 0 then
        break
    end
    C.usleep(1000)
    table.remove(pending, 1)()
end
assert(#order == 4 and order[1].picture == bytes and order[2] == "format")
assert(order[3] == "worker" and order[4].title == "Story" and order[4].subtitle == nil)
assert(not Jobs.active and #Jobs.queue == 0)
print("PASS  LuaJIT worker, cancellation, priority, binary transfer, JSON null and error recovery")
