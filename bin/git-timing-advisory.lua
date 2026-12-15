-- Review hints only. Git supplies the staged patch, never working tree source.
local M = {}
local kinds = {zig="zig", rs="rust", elm="elm", roc="roc", js="js", mjs="js",
    cjs="js", jsx="js", sh="shell", bash="shell", wat="wat", wast="wat"}
local function any(s, patterns)
    for _, pattern in ipairs(patterns) do
        if s:find(pattern) then return true end
    end
end

local clocks = {
    zig={"%f[%w_]timer%.start%s*%(", "%f[%w_]instant%.now%s*%(", "time%.%w*timestamp%s*%(",
        "timestamp%.now%s*%(", "clock_monotonic", "clock_realtime", "clock%.awake", "clock%.real"},
    rust={"instant::now%s*%(", "systemtime::now%s*%(", "%.elapsed%s*%(", "utc::now%s*%("},
    js={"performance%.now%s*%(", "date%.now%s*%(", "process%.hrtime", "new%s+date%s*%(%s*%)%.gettime"},
    elm={"%f[%w_]time%.now%f[^%w_]"},
    roc={"%f[%w_]utc%.now", "%f[%w_]time%.now", "datetime%.now", "instant%.now", "clock%.now"},
    wat={"clock_time_get", "performance_now", "date_now", "wall_clock", "monotonic_clock",
        "%$now%f[^%w_]", '"now"'},
}
local function shell(s)
    if s:match("^%s*#") then return end
    s = (";" .. s):gsub("%s+#.*$", "")
    if s:find("sleep%s") then
        local command = s:gsub("%f[%w]then%s+", ""):gsub("%f[%w]do%s+", "")
        if command:find("[;&|(]%s*sleep%s") or command:find("[;&|(]%s*/[%w/]+/sleep%s")
            or command:find("[;&|(]%s*command%s+sleep%s") then return "sleep" end
    end
    if s:find("%$%{?EPOCHREALTIME%f[^%w_]") or s:find("%$%{?SECONDS%f[^%w_]")
        or s:find("%$%{?EPOCHSECONDS%f[^%w_]") or s:find("%f[%a]date%s+[^;&|)]-%%s")
        or s:find("[;&|(]%s*time%s+") then return "clock" end
end

function M.classify(path, line)
    local ext = path:lower():match("%.([%w_]+)$")
    local kind = ext and kinds[ext] or nil
    if not ext and not path:match("/?%.[^/]+$") then kind = "shell" end
    if not kind or #line > 8192 then return end
    local s = line:lower()
    if (s:find("timeout") and not s:find("settimeout")) or s:find("deadline") or s:find("watchdog") then return end
    if kind == "shell" then return shell(line) end
    if kind == "wat" then
        s = s:gsub(";;.*$", ""):gsub("%(;.-;%)", ""):gsub("%-", "_")
        if s:find("%f[%w_]sleep%f[^%w_]") then return "sleep" end
    else
        s = s:gsub('".-"', '""'):gsub("'.-'", "''"):gsub("%/%*.-%*/", "")
        if kind == "js" then s = s:gsub("\096.-\096", "") end
        local marker = ({roc="#", elm="%-%-"})[kind] or "//"
        s = s:gsub(marker .. ".*$", "")
        if s:find("%f[%w_]sleep%s*%(") or s:find("%f[%w_]nanosleep%s*%(")
            or s:find("%f[%w_]usleep%s*%(") then return "sleep" end
        if kind == "js" then
            local resolve = s:match("new%s+promise%s*%(%s*%(?%s*([%w_$]+)%s*%)?%s*=>")
            local callback = s:match("settimeout%s*%(%s*([%w_$]+)%s*,")
            if callback and (callback == "resolve" or callback == resolve) then return "sleep" end
        end
        if kind == "elm" and s:find("process%.sleep%f[^%w_]") then return "sleep" end
        if kind == "roc" and s:find("%f[%w_]sleep[%w_]*!") then return "sleep" end
    end
    if any(s, clocks[kind]) then return "clock" end
end

-- A bounded peek at a core Wasm import section. No execution or disassembly.
-- Look for length-prefixed names only within that section, never in debug or data.
local function uleb(s, i)
    local n, factor = 0, 1
    for _ = 1, 5 do
        local b = s:byte(i)
        if not b then return end
        n, i = n + (b % 128)*factor, i + 1
        if b < 128 then return n, i end
        factor = factor * 128
    end
end

local names = {"clock_time_get", "performance_now", "date_now", "now", "sleep", "nanosleep",
    "emscripten_get_now", "emscripten_sleep"}
local function imports(bytes)
    local found = {}
    if not bytes or bytes:sub(1, 8) ~= "\0asm\1\0\0\0" then return found end
    local pos = 9
    while pos <= #bytes do
        local id = bytes:byte(pos)
        local size, start = uleb(bytes, pos+1)
        if not size or id > 2 then break end
        pos = start + size
        if id == 2 then
            local section = bytes:sub(start, pos-1)
            for _, name in ipairs(names) do
                if section:find(string.char(#name)..name, 1, true) then found[name] = true end
            end
            break
        end
    end
    return found
end

-- Only these literal labels may cross the boundary into the statistics log.
local constructs = {
    sleep={"setTimeout", "Process.sleep", "Thread.sleep", "nanosleep", "usleep", "sleep"},
    clock={"performance.now","Date.now","process.hrtime","Instant::now","SystemTime::now",
        "Timer.start","Timestamp.now","Instant.now","Time.now","Utc.now","clock_time_get",
        "EPOCHREALTIME","EPOCHSECONDS","SECONDS","elapsed","date"},
}
local function label(what, text)
    local lower = text:lower()
    for _, name in ipairs(constructs[what]) do
        if lower:find(name:lower(),1,true) then return name end
    end
end

function M.scan(lines, blob, record)
    local path, number, old, new
    local hits = {}
    for line in lines do
        if line:find("^diff %-%-git ") then
            path, number, old, new = nil, nil, nil, nil
        elseif number and line:sub(1,1) == "+" then
            local what = M.classify(path, line:sub(2))
            if what then
                hits[#hits+1] = ("%s:%d (%s)"):format(path, number, what)
                if record then
                    pcall(record, what=="clock" and "wall-clock" or "sleep",
                        {path=path,line=number,construct=label(what,line)})
                end
            end
            number = number + 1
        elseif number and line:sub(1,1) == " " then
            number = number + 1
        elseif line:find("^index ") then
            old, new = line:match("^index (%x+)%.%.(%x+)")
        elseif line:find("^%+%+%+ ") then
            path = line:match('^%+%+%+ "?b/([^\t]+)') -- Git appends TAB for spaces
            if path then path = path:gsub('"$', '') end
        elseif path and line:find("^@@ ") then
            number = tonumber(line:match("^@@ %-%d+,?%d* %+(%d+)"))
        elseif blob and new and line:find("^Binary files ") then
            local wasm = line:match(" and b/(.+%.wasm) differ$")
            if wasm then
                local before = imports(blob(old))
                local after = imports(blob(new))
                for _, name in ipairs(names) do
                    if after[name] and not before[name] then
                        hits[#hits+1] = wasm .. " (possible import " .. name .. ")"
                        if record then
                            pcall(record,name:find("sleep") and "sleep" or "wall-clock",
                                {path=wasm,construct=name})
                        end
                        if #hits>=5 then break end
                    end
                end
            end
        end
        if #hits >= 5 then break end
    end
    if #hits == 0 then return "" end
    return "Timing advisory (nonblocking, up to 5 matches)\n  " .. table.concat(hits, "\n  ") ..
        "\nUse CPU time or retired instructions for work, verified operation counts for growth.\n" ..
        "Reserve wall time for a final hang timeout. In tests, inject clocks or wait for events instead of sleeping.\n" ..
        "Ignore legitimate deadlines and unrelated app behavior. See performance-profiling.\n"
end

if ... == "module" then return M end

local function blob(id)
    if not id:find("[^0]") then return "" end
    local input = io.popen("git cat-file blob " .. id, "r") -- hex from Git's index header
    if not input then return "" end
    local bytes = input:read(1024*1024)
    input:close()
    return bytes
end

local diff = assert(io.popen("git -c core.quotePath=true diff --cached --no-ext-diff --no-textconv " ..
    "--no-color --src-prefix=a/ --dst-prefix=b/ --full-index --unified=0 --diff-filter=ACMRT --", "r"))
local events
local message = M.scan(diff:lines(), blob, function(rule,data)
    events = events or dofile(os.getenv("HOME").."/dotfiles/bin/src/gate_events.lua")
    events.record(rule,"advisory",data)
end)
diff:close()
io.stderr:write(message)
