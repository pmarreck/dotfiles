-- Only named decision points may emit. Never serialize caller-provided objects,
-- messages, command text, exception reasons or the process environment.
local json = require("cjson.safe")
local ffi = require("ffi")
local bit = require("bit")
local M = {}
local rules = {
    ["wall-clock"]="timing", sleep="timing", ["file-lines"]="file-size",
    ["staged-lines"]="commit-size", ["conflict-markers"]="conflicts",
    ["dependency-path"]="dependencies", ["pending-fix"]="pending-fix",
    ["american-english"]="spelling", ["home-depth"]="traversal",
    ["top-level-walk"]="traversal", ["store-walk"]="traversal",
    ["forced-git-rm"]="rm", ["empty-rm-operand"]="rm", ["unsafe-rm"]="rm",
    ["bare-glob"]="glob", ["private-memory"]="memory",
    ["author-trailer"]="attribution", shellcheck="shellcheck",
    ["tmpdir-use"]="tmpdir",
}
local actions = {advisory=true, blocked=true, overridden=true}
local languages = {rs="rust",sh="bash",bash="bash",js="javascript",mjs="javascript",
    cjs="javascript",jsx="javascript",zig="zig",roc="roc",elm="elm",wat="wat",wasm="wasm",wast="wat"}
local function harness()
    local env = os.getenv
    if env("GATE_STATS_HARNESS")=="codex" or env("CODEX_THREAD_ID") then return "codex" end
    if env("CLAUDECODE") then return "claude" end
    if env("GROK_SESSION_ID") then return "grok" end
    if env("ANTIGRAVITY_SESSION_ID") then return "agy" end
    return "unknown"
end
local function project()
    local cwd = os.getenv("GATE_STATS_CWD") or os.getenv("PWD") or ""
    local base = (os.getenv("HOME") or "") .. "/Code/"
    if cwd:sub(1,#base)==base then return cwd:sub(#base+1):match("^[^/]+") end
    return cwd:match("([^/]+)/?$")
end
local function id()
    local f = assert(io.open("/dev/urandom","rb"))
    local bytes = f:read(6)
    f:close()
    assert(bytes and #bytes==6)
    return (bytes:gsub(".",function(b) return ("%02x"):format(b:byte()) end))
end
-- A grouping key for sanitized fields only. No command hashes or source hashes.
local function fingerprint(s)
    local h = 5381
    for i=1,#s do h = bit.tobit(h*33 + s:byte(i)) end
    return bit.tohex(h)
end
local function clean(s, limit)
    if type(s)=="string" and #s<=limit and not s:find("%c") then return s end
end
function M.make(rule, action, args, ctx)
    if not rules[rule] or not actions[action] then return end
    args, ctx = args or {}, ctx or {}
    local now = ctx.now or os.time()
    local name = clean(ctx.project or project(),120) or "unknown"
    local e = {v=1, id=ctx.id or id(), epoch=now, at=os.date("!%Y-%m-%dT%H:%M:%SZ",now),
        project=name, harness=ctx.harness or harness(), gate=rules[rule],
        rule=rule, version=1, action=action}
    local path = clean(args.path,280)
    if path and not path:find("^[/\\]") and not path:find("^%a:") and not ("/"..path.."/"):find("/../",1,true) then
        e.path = path
        e.language = languages[path:lower():match("%.([%w]+)$")]
    end
    local construct = clean(args.construct,64)
    if construct and construct:match("^[%w_%.:!%-$]+$") then e.construct=construct end
    for _,key in ipairs({"line","value","limit"}) do
        local n = args[key]
        if type(n)=="number" and n>=0 and n<1e12 and n%1==0 then e[key]=n end
    end
    e.fingerprint = fingerprint(table.concat({name,rule,e.version,path and e.path or "",
        e.line or "",e.construct or ""},"\0"))
    return e
end

-- The directory is private and machine-local. Serialize short appends and
-- rotation with one nonblocking lock, so a busy reporter cannot delay a hook.
ffi.cdef[=[
int mkdir(const char *path, unsigned int mode);
int open(const char *path, int flags, ...);
int close(int fd);
int flock(int fd, int operation);
long write(int fd, const void *buf, unsigned long count);
long read(int fd, void *buf, unsigned long count);
long long lseek(int fd, long long offset, int whence);
]=]
local C = ffi.C
local create, append, nofollow, nonblock = 64,1024,131072,2048
if ffi.os=="OSX" then create,append,nofollow,nonblock=512,8,256,4 end
local function directory()
    local base = os.getenv("XDG_STATE_HOME")
    if not base or base:sub(1,1)~="/" then base = assert(os.getenv("HOME")) .. "/.local/state" end
    assert(base:sub(1,1)=="/" and (ffi.os=="Linux" or ffi.os=="OSX"),"unsupported state directory")
    return base .. "/gate-stats"
end
local function open(path,flags)
    return C.open(path,flags+nofollow+nonblock,ffi.new("int",384)) -- 0600
end
local function with_lock(write, fn)
    local dir = directory()
    local lock = open(dir.."/lock",write and create+1 or 0)
    if lock < 0 and ffi.errno()==2 then
        if not write then return {} end
        for prefix in (dir.."/"):gmatch("()/") do
            if prefix>1 then C.mkdir(dir:sub(1,prefix-1),448) end -- 0700
        end
        lock = open(dir.."/lock",create+1)
    end
    assert(lock>=0,"cannot open gate-stats lock")
    local ok, result = pcall(function()
        assert(C.flock(lock,6)==0,"gate-stats log busy") -- LOCK_EX | LOCK_NB
        return fn(dir.."/events.jsonl")
    end)
    C.close(lock)
    if not ok then error(result,0) end
    return result
end
local capacity = 2*1024*1024
function M.append(row)
    local line = assert(json.encode(row)) .. "\n"
    assert(#line<4096)
    return with_lock(true,function(path)
        local fd = open(path,create+append+1)
        assert(fd>=0,"cannot open gate-stats log")
        local size = tonumber(C.lseek(fd,0,2))
        if size < 0 then C.close(fd); error("invalid gate-stats log") end
        if size+#line>capacity then
            C.close(fd)
            assert(os.rename(path,path..".1"))
            fd = open(path,create+append+1)
            assert(fd>=0,"cannot rotate gate-stats log")
            size = 0
        end
        -- A record cut short, as by a crash during a write, has no newline. Start on a fresh line so this record
        -- does not join it and get lost too.
        if size>0 then
            local reader = open(path,0)
            if reader>=0 then
                local last = ffi.new("char[1]")
                if tonumber(C.lseek(reader,size-1,0))==size-1 and tonumber(C.read(reader,last,1))==1 and last[0]~=10 then
                    line = "\n"..line
                end
                C.close(reader)
            end
        end
        local n = C.write(fd,line,#line)
        C.close(fd)
        assert(n==#line,"incomplete gate-stats write")
        return row.id or true
    end)
end
function M.record(...)
    if os.getenv("GATE_STATS_DISABLED")=="1" then return end
    local event=assert(M.make(...))
    pcall(function()
        local meta=arg[1]=="record-hook" and io.read("*a") or os.getenv("GATE_STATS_CONTEXT")
        local context=dofile(os.getenv("HOME").."/dotfiles/bin/src/gate_context.lua")
        context.attach(event,meta and json.decode(meta) or {},os.getenv)
    end)
    return M.append(event)
end
function M.read()
    local chunks = with_lock(false,function(path)
        local data = {}
        for _,file in ipairs({path..".1",path}) do
            local fd = open(file,0)
            if fd>=0 then
                local buf = ffi.new("char[?]",capacity)
                local n = tonumber(C.read(fd,buf,capacity))
                C.close(fd)
                assert(n>=0,"cannot read log")
                data[#data+1] = {name=file:match("[^/]*$"),text=ffi.string(buf,n)}
            elseif ffi.errno()~=2 then error("cannot open log") end
        end
        return data
    end)
    -- Each skipped record is reported with its file and line. A last line without its newline was cut short, as by
    -- a crash during a write; anything else that does not decode to a known record is damaged.
    local rows, bad, problems = {},0,{}
    for _,chunk in ipairs(chunks) do
        local data, start, number = chunk.text, 1, 0
        while start<=#data do
            local stop = data:find("\n",start,true)
            local line = data:sub(start,(stop or #data+1)-1)
            number = number+1
            if line~="" then
                local r = json.decode(line)
                if type(r)=="table" and r.v==1 and type(r.epoch)=="number" and
                    ((rules[r.rule] and actions[r.action] and type(r.id)=="string" and type(r.fingerprint)=="string")
                    or (r.target and r.feedback)) then rows[#rows+1]=r
                else
                    bad = bad+1
                    problems[#problems+1] = {file=chunk.name,line=number,cut_short=not stop}
                end
            end
            start = (stop or #data)+1
        end
    end
    return rows,bad,problems
end
-- For shell hooks, pass only static rule codes. Hook wrappers absorb errors.
if ...=="record" or ...=="record-hook" then M.record(arg[2],arg[3]) end
return M
