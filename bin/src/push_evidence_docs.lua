-- Documentation that no check reads, and the code hash that leaves it out, shared by git-push-evidence and
-- dotfiles-host-evidence. new(git, fail) takes git(arguments), which returns Git's output and exit status, and
-- fail(message), which reports and exits.
local M={}
function M.new(git, fail)
	local function quote(s) return "'"..s:gsub("'", "'\\''").."'" end
	local function trim(s) return (s or ''):gsub('[\r\n]+$','') end
	local function blob(sha,path)
		local kind,krc=git('ls-tree '..quote(sha)..' -- '..quote(path))
		if krc~=0 then fail('cannot inspect committed '..path) end
		if kind=='' then return nil end
		if not kind:match('^100%d+ blob ') then fail(path..' must be a regular committed file') end
		local data,drc=git('show '..quote(sha..':'..path)); if drc~=0 then fail('cannot read committed '..path) end
		return data
	end
	-- Documentation does not change what the checks build or test, so a tip whose commits since the last code change
	-- touch only documentation reuses that commit's evidence (owner 2026-11-27). CI still tests the pushed tip. Any
	-- documentation file is an input, not prose, when its path names tests, fixtures, data or examples, where tests
	-- read such files; a rename is a deletion plus an addition. .dirtree-state, the dirtree tool's committed tree state
	-- and annotations, is documentation by its exact name (owner 2026-12-07); a name that only ends in .dirtree-state
	-- is not. Checks also read documentation that lives outside those words. The commit names those paths in
	-- .push-test-inputs, and this clone may add pushEvidence.testInput. The committed list is the tree of the commit
	-- being classified, so the declaration travels with that tree. A star matches one path component and does not
	-- cross a slash. A pattern that leaves the tree refuses the push: a missed input would reuse evidence for a tip
	-- the checks can reject.
	-- The rules live in documentation-rules beside this module, which nix/code-source.nix also reads.
	local rules_path=(debug.getinfo(1,'S').source:match('^@(.*)/[^/]*$') or '.')..'/documentation-rules'
	local doc_extensions,doc_names,doc_exact_names,input_words={},{},{},{}
	do
		local f=io.open(rules_path,'rb')
		if not f then fail('cannot read the documentation rules at '..rules_path) end
		local sets={extension=doc_extensions,name=doc_names,exact=doc_exact_names}
		for line in f:read('*a'):gmatch('[^\n]+') do
			local kind,value=line:match('^(%S+) (%S+)$')
			if kind=='input-word' then input_words[#input_words+1]=value
			elseif kind and sets[kind] then sets[kind][value]=true
			elseif line:match('%S') and not line:match('^#') then fail('unreadable documentation rule: '..line) end
		end
		f:close()
	end
	local function valid_test_input_pattern(pattern)
		if pattern=='' or pattern:sub(1,1)=='/' or pattern:find('\\',1,true) or pattern:find('**',1,true) then return false end
		for component in (pattern..'/'):gmatch('([^/]*)/') do
			if component=='' or component=='.' or component=='..' then return false end
		end
		return true
	end
	local function glob_match(pattern,path)
		local lua='^'
		for i=1,#pattern do
			local c=pattern:sub(i,i)
			if c=='*' then lua=lua..'[^/]*'
			elseif c:match('[%^%$%(%)%%%.%[%]%+%-%?]') then lua=lua..'%'..c
			else lua=lua..c end
		end
		return path:match(lua..'$')~=nil
	end
	local function add_test_input_patterns(text,into,origin)
		for line in (text or ''):gmatch('[^\r\n]+') do
			local pattern=line:gsub('#.*$',''):match('^%s*(.-)%s*$')
			if pattern~='' then
				if not valid_test_input_pattern(pattern) then
					fail('push test input pattern from '..origin..' must be a relative path or a single-segment glob, not '..pattern)
				end
				into[#into+1]=pattern
			end
		end
	end
	local config_test_inputs
	local function configured_test_inputs()
		if config_test_inputs then return config_test_inputs end
		config_test_inputs={}
		local text,trc=git('config --get-all pushEvidence.testInput')
		if trc~=0 and trc~=1 then fail('cannot read pushEvidence.testInput') end
		if trc==0 then add_test_input_patterns(text,config_test_inputs,'pushEvidence.testInput') end
		return config_test_inputs
	end
	local function test_input_patterns(sha)
		local patterns={}
		for _,pattern in ipairs(configured_test_inputs()) do patterns[#patterns+1]=pattern end
		local text=blob(sha,'.push-test-inputs')
		if text then add_test_input_patterns(text,patterns,sha..':.push-test-inputs') end
		return patterns
	end
	local function is_declared_test_input(path,patterns)
		for _,pattern in ipairs(patterns) do
			if glob_match(pattern,path) then return true end
		end
		return false
	end
	local function path_names_test_input(path)
		local lower=path:lower()
		for _,word in ipairs(input_words) do
			if lower:find(word,1,true) then return true end
		end
		return false
	end
	local function is_documentation(path)
		local name=path:match('([^/]+)$'); local extension=name:match('%.([^.]+)$')
		if doc_exact_names[name] then return true end
		if not extension then return doc_names[name:upper()]==true end
		if doc_extensions[extension:lower()] then
			return not path_names_test_input(path)
		end
		return false
	end
	-- Documentation the checks leave out: neither a declared test input nor anything but documentation.
	local function excluded(path,patterns)
		return is_documentation(path) and not is_declared_test_input(path,patterns)
	end
	-- Test input patterns from .push-test-inputs text on disk, plus this clone's pushEvidence.testInput.
	local function file_test_input_patterns(text,origin)
		local patterns={}
		for _,pattern in ipairs(configured_test_inputs()) do patterns[#patterns+1]=pattern end
		add_test_input_patterns(text,patterns,origin)
		return patterns
	end
	local function documentation_only(parent,commit)
		local patterns=test_input_patterns(commit)
		local changed,crc=git('diff --no-renames --name-only -z '..quote(parent)..' '..quote(commit)..' --')
		if crc~=0 then fail('cannot compare '..commit..' with its parent') end
		for path in changed:gmatch('([^%z]+)') do
			if is_declared_test_input(path,patterns) or not is_documentation(path) then return false end
		end
		return true
	end
	-- The most recent first-parent ancestor (or the commit itself) whose own change is not documentation-only.
	local function evidence_commit(sha)
		local current=sha
		for _=1,200 do
			local parent,prc=git('rev-parse --verify --quiet '..quote(current..'^1'))
			if prc~=0 then break end
			parent=trim(parent)
			if not documentation_only(parent,current) then break end
			current=parent
		end
		return current
	end
	-- The code hash of a tree: its recursive listing without documentation, hashed as a Git blob. Content that
	-- differs only in documentation shares the hash and so shares its test evidence. Declared test inputs come from
	-- the .push-test-inputs in that same tree, and from this clone's pushEvidence.testInput.
	local function code_hash(treeish)
		local patterns=test_input_patterns(treeish)
		local listing,rc=git('ls-tree -r -z --full-tree '..quote(treeish))
		if rc~=0 then fail('cannot list '..treeish) end
		local kept={}
		for entry in listing:gmatch('([^%z]+)') do
			local path=entry:match('^%d+ %a+ %x+\t(.*)$')
			if not path then fail('cannot read the tree listing of '..treeish) end
			if not excluded(path,patterns) then kept[#kept+1]=entry end
		end
		local temp=os.tmpname()
		local f=io.open(temp,'wb')
		if not f or not f:write(table.concat(kept,'\0')) or not f:close() then
			os.remove(temp); fail('cannot write the code listing of '..treeish)
		end
		local hash,hrc=git('hash-object -- '..quote(temp))
		os.remove(temp)
		hash=trim(hash)
		if hrc~=0 or not hash:match('^%x+$') then fail('cannot hash the code listing of '..treeish) end
		return hash
	end
	return {blob=blob,is_documentation=is_documentation,documentation_only=documentation_only,excluded=excluded,
		file_test_input_patterns=file_test_input_patterns,
		evidence_commit=evidence_commit,code_hash=code_hash}
end
return M
