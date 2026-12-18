-- Darwin push checks under the fleet's Mac builder switch (owner request 2026-12-10, fleet tracking
-- 01a26238955e7b418c1c0c7aa39ae1b7). The Mac builder is normally included, and then a declared
-- checks.*-darwin.* attribute is required like any other. Mechatron Prime CI owns the switch; the gate reads
-- it through the client command (git config pushEvidence.darwinClient, default mechatron-ci). Anything
-- uncertain (no client, a timeout, malformed JSON, an unknown mode) means included, so nothing is waived.
--
-- While the Mac builder is excluded, a push may skip missing Darwin checks, within a limit measured in history
-- rather than in push events (owner decision 2026-12-10): at most COMMIT_LIMIT code commits since the last commit
-- whose Darwin checks passed. Documentation-only commits do not count. Past the limit, a push needs an override
-- naming its tip, which is printed and logged. Counting history makes racing, failed and repeated pushes
-- harmless: git serializes ref updates, so a push that loses a race must rebase onto the winner, and then the
-- winner's commits count too; a push that fails changes nothing. Every commit whose Darwin checks pass is recorded
-- in this clone under RECORD_PREFIX, which also keeps it reachable. A clone with no recent record counts more
-- commits and asks for an override sooner. Every other required check is verified before this module runs, and
-- no exclusion relaxes one.
local cjson=require('cjson.safe')
local M={}
M.STATUS_SCHEMA='mechatron-darwin-status/v1'
M.OVERRIDE_VARIABLE='PUSH_EVIDENCE_DARWIN_OVERRIDE'
M.COMMIT_LIMIT=10
M.RECORD_PREFIX='refs/push-evidence/darwin-verified/'
-- rev-list reads at most this many commits since a record; a longer stretch counts as over the limit.
M.WALK_LIMIT=500

local function shell_quote(s) return "'"..s:gsub("'","'\\''").."'" end

-- Runs the client with a bounded wait. stdout is the JSON reply; stderr is kept apart so a notice cannot corrupt it.
local function run_client(ctx,arguments)
	local errors=os.tmpname()
	local command=shell_quote(ctx.timer)..' --kill-after=2s '..ctx.limit..'s '..shell_quote(ctx.client)..' '..
		arguments..' 2>'..shell_quote(errors)
	local pipe=assert(io.popen('('..command..'); printf "\\0%s" "$?"','r'))
	local data=pipe:read('*a'); pipe:close()
	local handle=io.open(errors,'r'); local stderr=handle and handle:read('*a') or ''; if handle then handle:close() end
	os.remove(errors)
	local body,status=data:match('^(.*)%z(%d+)$')
	return body or '',tonumber(status) or -1,stderr
end

-- Returns the status table, or nil and the reason it cannot be trusted.
function M.status(ctx)
	local body,rc,stderr=run_client(ctx,'darwin status --json')
	if rc==124 or rc==137 then return nil,'the availability status did not answer within '..ctx.limit..'s' end
	if rc~=0 then
		local said=stderr:match('[^\r\n]+')
		return nil,'the availability status was unavailable ('..ctx.client..' exited '..rc..(said and ': '..said or '')..')'
	end
	local status=cjson.decode(body)
	if type(status)~='table' or status.schema~=M.STATUS_SCHEMA then return nil,'the availability status was not '..M.STATUS_SCHEMA end
	if status.mode~='included' and status.mode~='excluded' then return nil,'the availability status named an unknown mode' end
	local generation=status.generation
	if type(generation)~='number' or generation<0 or generation%1~=0 then return nil,'the availability status had no valid generation' end
	if status.reason~=nil and type(status.reason)~='string' then return nil,'the availability status had a malformed reason' end
	return status
end

-- The override names the one tip it covers, so a variable left exported cannot authorize a later push.
function M.override(value,tips)
	if value==nil or value=='' then return nil end
	local prefix,reason=value:match('^(%x+):%s*(.-)%s*$')
	if not prefix or #prefix<7 or reason=='' then
		return nil,M.OVERRIDE_VARIABLE..' must be "TIP: reason", where TIP is at least 7 hex digits of the pushed commit'
	end
	prefix=prefix:lower()
	local match
	for _,tip in ipairs(tips) do
		if tip:sub(1,#prefix)==prefix then
			if match and match~=tip then return nil,M.OVERRIDE_VARIABLE..' prefix '..prefix..' matches more than one pushed tip' end
			match=tip
		end
	end
	if not match then
		return nil,M.OVERRIDE_VARIABLE..' names '..prefix..', which is not a tip whose Darwin checks this push would skip. '..
			'An override covers exactly one tip.'
	end
	return {reason=reason,tip=match}
end

-- Code commits in base..tip, counting at most cap+1 of them. ctx.code_change(commit) says whether a commit changes
-- anything but documentation. A stretch longer than WALK_LIMIT counts as cap+1, and the second result is then true.
function M.code_commits(ctx,base,tip,cap)
	local listed,rc=ctx.git('rev-list --max-count='..(M.WALK_LIMIT+1)..' '..shell_quote(base..'..'..tip))
	if rc~=0 then return cap+1 end
	local commits={}
	for commit in listed:gmatch('%x+') do commits[#commits+1]=commit end
	if #commits>M.WALK_LIMIT then return cap+1,true end
	local count=0
	for _,commit in ipairs(commits) do
		if ctx.code_change(commit) then
			count=count+1
			if count>cap then return count end
		end
	end
	return count
end

-- The recorded Darwin-verified ancestor of tip with the fewest code commits since it, or nil.
function M.baseline(ctx,tip)
	local listed,rc=ctx.git('for-each-ref '..shell_quote('--format=%(objectname)')..' '..shell_quote(M.RECORD_PREFIX))
	if rc~=0 then return nil end
	local best,tried=nil,{}
	for sha in listed:gmatch('%x+') do
		if not tried[sha] then
			tried[sha]=true
			local _,arc=ctx.git('merge-base --is-ancestor '..shell_quote(sha)..' '..shell_quote(tip))
			if arc==0 then
				local count,long=M.code_commits(ctx,sha,tip,best and best.count or M.COMMIT_LIMIT)
				if not best or count<best.count then best={sha=sha,count=count,long=long} end
			end
		end
	end
	return best
end

-- A ref name for the record of a push to remote ref name, such as refs/heads/yolo, or nil for --check.
local function record_key(ref)
	local name=ref and ref:match('^refs/(.+)$') or 'checked'
	return name:gsub('[^%w/_.-]','_')
end

local function record(ctx,entry)
	local keys,done={},{}
	for _,update in ipairs(ctx.updates[entry.tip] or {}) do keys[#keys+1]=record_key(update.ref) end
	if #keys==0 then keys[1]=record_key(nil) end
	for _,key in ipairs(keys) do
		if not done[key] then
			done[key]=true
			local _,rc=ctx.git('update-ref '..shell_quote(M.RECORD_PREFIX..key)..' '..shell_quote(entry.evidence))
			if rc~=0 then ctx.write('Push evidence: notice: could not record '..entry.evidence:sub(1,12)..' as Darwin-verified.\n') end
		end
	end
end

local function describe(entry)
	return entry.tip:sub(1,12)..(entry.evidence~=entry.tip and ' (evidence commit '..entry.evidence:sub(1,12)..')' or '')
end

local function list_checks(entries)
	local lines={}
	for _,entry in ipairs(entries) do
		for _,attribute in ipairs(entry.attributes) do lines[#lines+1]='Push evidence:   '..attribute..' for '..describe(entry) end
	end
	return table.concat(lines,'\n')
end

-- ctx: entries ({tip, evidence, attributes, installables}), updates (tip -> {ref, old, new}), query(installables)
-- -> output, status, evaluate(installables) -> output, status (derivation paths only), refuse(output, status) for a
-- failed query, git(args) -> output, status, code_change(commit),
-- write(text), fail(text), client, timer, limit, override (the variable's value), override_log (path),
-- repository (where the push goes, for the log).
function M.settle(ctx)
	local qualified,missing={},{}
	for _,entry in ipairs(ctx.entries) do
		local output,result=ctx.query(entry.installables)
		if result==0 and output:match('/nix/store/[a-z0-9]+%-[^\r\n]+') then qualified[#qualified+1]=entry
		elseif result==124 or result==137 then ctx.refuse(output,result)
		else missing[#missing+1]=entry end
	end
	if #qualified>0 then
		local count=0
		for _,entry in ipairs(qualified) do count=count+#entry.attributes; record(ctx,entry) end
		ctx.write('Push evidence: verified '..count..' Darwin check target(s).\n')
	end
	if #missing==0 then return end
	local listing=list_checks(missing)
	local status,why=M.status(ctx)
	if not status or status.mode~='excluded' then
		ctx.fail('missing Darwin check output for:\n'..listing..'\nPush evidence: the Mac builder is '..
			(status and ('included (generation '..status.generation..')') or ('treated as included: '..why))..
			', so Darwin evidence is required. No tests were run. Prepare explicitly with git-push-evidence --prepare REV, then retry.')
	end
	local reason=status.reason and status.reason~='' and status.reason or 'no reason given'
	-- Evaluating a Darwin check needs no Mac builder, so a check that does not evaluate is broken, not unbuilt.
	for _,entry in ipairs(missing) do
		local output,result=ctx.evaluate(entry.installables)
		if result==124 or result==137 then ctx.refuse(output,result) end
		if result~=0 or not output:match('/nix/store/[a-z0-9]+%-[^\r\n]+%.drv') then
			ctx.write(output or '')
			ctx.fail('the Darwin checks for '..describe(entry)..' do not evaluate. Evaluation needs no Mac builder, so they are '..
				'not skipped while it is excluded; fix the flake.')
		end
	end
	local tips={}
	for _,entry in ipairs(missing) do tips[#tips+1]=entry.tip end
	local override,problem=M.override(ctx.override,tips)
	if problem then ctx.fail(problem) end
	local within,over={},{}
	for _,entry in ipairs(missing) do
		local base=M.baseline(ctx,entry.tip)
		local line
		if not base then
			line='Push evidence:   '..describe(entry)..': this clone has no record of an ancestor whose Darwin checks passed'
		elseif base.count>M.COMMIT_LIMIT then
			line='Push evidence:   '..describe(entry)..': more than '..(base.long and (M.WALK_LIMIT..' commits') or
				(M.COMMIT_LIMIT..' code commits'))..' since Darwin checks last passed at '..base.sha:sub(1,12)
		else
			within[#within+1]='Push evidence:   '..describe(entry)..': '..base.count..' of '..M.COMMIT_LIMIT..
				' code commits since Darwin checks last passed at '..base.sha:sub(1,12)
		end
		if line then over[#over+1]={entry=entry,line=line} end
	end
	local overridden
	if #over>0 then
		local lines={}
		for _,item in ipairs(over) do lines[#lines+1]=item.line end
		if #over>1 or not override or override.tip~=over[1].entry.tip then
			ctx.fail('missing Darwin check output for:\n'..listing..'\nPush evidence: the Mac builder is excluded (generation '..
				status.generation..': '..reason..'), but skipping Darwin checks is limited to '..M.COMMIT_LIMIT..
				' code commits since they last passed:\n'..table.concat(lines,'\n')..'\n'..
				'Push evidence: build them once the Mac builder is back (git-push-evidence --prepare REV), or override for one tip:\n'..
				'Push evidence:   '..M.OVERRIDE_VARIABLE..'="'..over[1].entry.tip:sub(1,12)..': why Darwin checks can wait" git push ...')
		end
		overridden=over[1]
		within[#within+1]=overridden.line..'; skipped by override: '..override.reason
		-- One JSON record per line (schema darwin-override/1), so a reason with a tab or line break stays one record.
		-- Overrides logged before 2026-12-18 are TSV lines in darwin-overrides.log, which this leaves as it was.
		local record=cjson.encode({schema='darwin-override/1',
			time=(os.date('%Y-%m-%dT%H:%M:%S%z'):gsub('([+-]%d%d)(%d%d)$','%1:%2')),
			repository=tostring(ctx.repository or 'check'),tip=override.tip,reason=override.reason})
		local log=record and ctx.override_log and io.open(ctx.override_log,'a')
		local logged=log and log:write(record,'\n')
		local closed=log and log:close()
		if not (logged and closed) then
			ctx.fail('cannot log the Darwin override to '..tostring(ctx.override_log)..'; nothing was skipped')
		end
	end
	ctx.write('Push evidence: ---------------------------------------------------------------------\n'..
		'Push evidence: DARWIN CHECKS SKIPPED'..(overridden and ' BY OVERRIDE' or '')..'. The Mac builder is excluded (generation '..
		status.generation..': '..reason..').\n'..
		'Push evidence: these required checks were NOT verified:\n'..listing..'\n'..
		table.concat(within,'\n')..'\n'..
		'Push evidence: every other required check was verified.\n'..
		'Push evidence: ---------------------------------------------------------------------\n')
end

return M
