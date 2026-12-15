-- Store only native identifiers. Resolve locations on demand after the
-- harness has flushed its log. Never open a path supplied by a hook payload.
local json = require("cjson.safe")
local M = {}
local function id(value)
    if type(value)=="string" and #value<=160 and value:match("^[%w_%-]+$") then return value end
end
local function object(v) return type(v)=="table" and v or {} end
local function integer(n)
    if type(n)=="number" and n>=0 and n%1==0 and n<1e12 then return n end
end

function M.attach(event, input, env)
    local p = object(input)
    local h = event.harness
    if id(p.conversationId) then h="agy"
    elseif h=="unknown" then
        local path = tostring(p.transcript_path or p.transcriptPath or "")
        if env("CODEX_THREAD_ID") or path:find("/.codex/",1,true) then h="codex"
        elseif env("GROK_SESSION_ID") or path:find("/.grok/",1,true) then h="grok"
        elseif env("ANTIGRAVITY_CONVERSATION_ID") then h="agy"
        elseif env("CLAUDE_CODE_SESSION_ID") or path:find("/.claude/",1,true) then h="claude" end
    end
    local sources = {
        codex={env("CODEX_THREAD_ID") or env("CODEX_SESSION_ID"),env("CODEX_TOOL_CALL_ID")},
        claude={env("CLAUDE_CODE_SESSION_ID") or env("CLAUDE_SESSION_ID"),env("CLAUDE_TOOL_USE_ID")},
        grok={env("GROK_SESSION_ID"),env("GROK_TOOL_CALL_ID")},
        agy={env("ANTIGRAVITY_CONVERSATION_ID"),env("ANTIGRAVITY_TOOL_CALL_ID")},
    }
    local fallback = sources[h]
    if not fallback then return end
    event.harness=h
    local session=id(p.conversationId or p.session_id or p.sessionId or p.thread_id or p.threadId)
    local call=id(p.tool_use_id or p.toolUseId or p.tool_call_id or p.toolCallId
        or p.call_id or p.callId or object(p.toolCall).id)
    -- Never borrow an enclosing tool ID for a distinct child invocation.
    if not session then session=id(fallback[1]); call=call or id(fallback[2]) end
    if session then
        event.context={session=session,call=call,step=h=="agy" and integer(p.step_index or p.stepIndex) or nil}
    end
end

local function has_id(items, call, kind)
    local any=false
    for _,item in ipairs(object(items)) do
        if type(item)=="table" and (not kind or item.type==kind) then
            any=true
            if call and (item.id==call or item.toolCallId==call) then return true,true end
        end
    end
    return false,any
end

-- The second result marks a real tool invocation eligible for --near.
local function matches(e,r)
    local c,h=e.context,e.harness
    if h=="codex" then
        local p=object(r.payload)
        if r.type=="event_msg" and p.type=="item_completed" then
            local item=object(p.item)
            if item.type=="CommandExecution" or item.type=="FileChange" or item.type=="McpToolCall" then
                return c.call and item.id==c.call,true
            end
        elseif r.type=="response_item" and (p.type=="function_call" or p.type=="custom_tool_call") then
            return c.call and p.call_id==c.call,true
        end
    elseif h=="claude" and r.type=="assistant" and r.sessionId==c.session then
        return has_id(object(r.message).content,c.call,"tool_use")
    elseif h=="grok" then
        local p=object(r.params)
        local u=object(p.update)
        if p.sessionId==c.session and u.sessionUpdate=="tool_call" then
            return c.call and u.toolCallId==c.call,true
        end
    elseif h=="agy" and r.type=="PLANNER_RESPONSE" then
        local exact,tool=has_id(r.tool_calls,c.call)
        return exact or (tool and c.step and r.step_index==c.step),tool
    end
end
function M.lookup(e,lines,near)
    local times={}
    if near then
        for delta=-10,10 do
            local epoch=e.epoch+delta
            times[os.date("!%Y-%m-%dT%H:%M:%S",epoch)]=delta
            times[epoch]=delta
        end
    end
    local exact,guess,best,tied
    local n=0
    for line in lines do
        n=n+1
        if near or e.context.step or (e.context.call and line:find(e.context.call,1,true)) then
            local r=object(json.decode(line))
            local hit,tool=matches(e,r)
            if hit then
                if exact then return {match="ambiguous"} end
                exact=n
            elseif near and tool then
                local t=r.timestamp or r.created_at
                if type(t)=="string" and t:sub(-1)=="Z" then t=t:sub(1,19) end
                local delta=times[t]
                if delta then
                    local distance=math.abs(delta)
                    if not best or distance<best then
                        best,guess,tied=distance,{match="approximate",line=n,offset_seconds=delta},false
                    elseif distance==best then tied=true end
                end
            end
        end
    end
    if exact then return {match="exact",line=exact} end
    if tied then return {match="ambiguous"} end
    return guess or {match="unresolved"}
end

local function quote(s) return "'"..s:gsub("'","'\\''").."'" end
function M.locate(e,near)
    local session=id(object(e.context).session)
    if not session then return {match="unavailable"} end
    local home=assert(os.getenv("HOME"))
    local roots={
        codex={(os.getenv("CODEX_HOME") or home.."/.codex").."/sessions",4,"*/rollout-*-", ".jsonl"},
        claude={(os.getenv("CLAUDE_CONFIG_DIR") or home.."/.claude").."/projects",2,"*/",".jsonl"},
        grok={(os.getenv("GROK_HOME") or home.."/.grok").."/sessions",3,"*/","/updates.jsonl"},
        agy={home.."/.gemini/antigravity-cli/brain",4,"*/","/.system_generated/logs/transcript.jsonl"},
    }
    local spec=roots[e.harness]
    if not spec or spec[1]:sub(1,1)~="/" then return {match="unavailable"} end
    local pattern=spec[3]..session..spec[4]
    local pipe=assert(io.popen("find "..quote(spec[1]).." -maxdepth "..spec[2]..
        " -type f -path "..quote(pattern).." -print0 2>/dev/null","r"))
    local names=pipe:read("*a")
    pipe:close()
    local path=names:match("^([^%z]+)%z$")
    if not path or path:find("%c") then return {match=names=="" and "missing" or "ambiguous"} end
    if not near and not e.context.call and not e.context.step then return {match="session",path=path} end
    local f=io.open(path,"r")
    if not f then return {match="missing"} end
    local result=M.lookup(e,f:lines(),near)
    f:close()
    result.path=path
    return result
end
return M
