-- Traversal limits for the shell hook and the argv-based search wrapper.
local M = {}
local source = debug.getinfo(1, "S").source:sub(2)
local glob = dofile((source:match("^(.*)/") or ".") .. "/glob_plan.lua")

local function set(words)
	local result = {}
	for word in words:gmatch("%S+") do result[word] = true end
	return result
end

local find_tools = set("find gfind bfs")
local fd_tools = set("fd fdfind")
local grep_tools = set("grep egrep fgrep ggrep ugrep rgrep")
local extra_walkers = set("ag ack du gdu dust ncdu tree updatedb")
local find_values = set([[
	-D -S -j -f -files0-from -mindepth -regextype -name -iname -lname -ilname
	-path -ipath -wholename -iwholename -regex -iregex -type -xtype -samefile
	-user -group -uid -gid -size -perm -links -inum -fstype -context
	-mtime -mmin -ctime -cmin -atime -amin -newer -anewer -cnewer
	-Bmin -Btime -Bnewer -asince -csince -msince -Bsince
	-printf -fprint -fprint0 -fls
]])
local rg_values = set([[
	-A -B -C -E -M -e -f -g -j -m -r -t -T
	--after-context --before-context --context --encoding --max-columns
	--regexp --file --glob --iglob --threads --max-count --replace --type
	--type-not --color --colors --context-separator --dfa-size-limit --engine
	--field-context-separator --field-match-separator --hostname-bin
	--hyperlink-format --ignore-file --max-filesize --path-separator
	--pre --pre-glob --regex-size-limit --sort --sortr --type-add --type-clear
]])
local fd_values = set([[
	-C -E -S -c -e -j -o -t --and --base-directory --exclude --type
	--extension --size --changed-within --change-newer-than --newer
	--changed-after --changed-before --change-older-than --older --owner
	--format --batch-size --ignore-file --color --ignore-contain --threads
	--max-results --path-separator --search-path --min-depth
]])
local grep_values = set("-A -B -C -D -d -e -f -m --regexp --file --directories --include --exclude --exclude-dir")
local tree_values = set("-o -P -I -H -T --charset --filelimit --sort --timefmt --houtro --hintro")

local function max_depth(current, value)
	local depth = value and value:match("^%d+$") and tonumber(value)
	return depth and math.max(current or 0, depth) or math.huge
end

local function find_arguments(tool, args, start)
	local roots, depth, expression = {}, nil, false
	local i = start
	while i <= #args do
		local word, value = args[i], args[i + 1]
		if word == "-maxdepth" then
			depth = max_depth(depth, value)
			i = i + 1
			expression = true
		elseif not expression and (word == "--help" or word == "--version") then
			return nil
		elseif word == "-exec" or word == "-execdir" or word == "-ok" or word == "-okdir" then
			expression = true
			repeat i = i + 1 until i > #args or args[i] == ";" or args[i] == "+"
		elseif find_values[word] then
			if word == "-f" then roots[#roots + 1] = value end
			i = i + 1
		elseif word == "-fprintf" then
			i = i + 2
			expression = true
		elseif word == "--" or word:match("^%-[EHLPXdsx]$") or word:match("^%-O%d*$") then
			-- These can precede the starting points.
		elseif word:match("^%-") or word == "(" or word == "!" then
			expression = true
		elseif not expression or tool == "bfs" then
			roots[#roots + 1] = word
		end
		i = i + 1
	end
	return roots, depth, #roots == 0
end

local function depth_option(tool, option)
	if tool == "rg" then return option == "-d" or option == "--max-depth" or option == "--maxdepth" end
	if fd_tools[tool] then return option == "-d" or option == "--max-depth" or option == "--exact-depth" end
	return tool == "tree" and option == "-L"
end

-- Read actual option tokens. A short option that takes a value owns the rest
-- of its cluster, so e.g. -gd2 in rg cannot supply a traversal limit.
local function option_at(tool, values, args, i, offset)
	local word = args[i]
	local short = word:sub(1, 2) ~= "--"
	local option, value
	if short then
		option = "-" .. word:sub(offset, offset)
		if depth_option(tool, option) or values[option] then
			value = word:sub(offset + 1)
			if value == "" then return option, args[i + 1], i + 2, 2 end
			return option, value, i + 1, 2
		end
		if offset < #word then return option, nil, i, offset + 1 end
	else
		option, value = word:match("^(%-%-[^=]+)=(.*)$")
		option = option or word
		if value == nil and (depth_option(tool, option) or values[option]) then
			return option, args[i + 1], i + 2, 2
		end
	end
	return option, value, i + 1, 2
end

function M.arguments(tool, args, start)
	start = start or 1
	if find_tools[tool] then return find_arguments(tool, args, start) end
	local grep, fd = grep_tools[tool], fd_tools[tool]
	local patterned = grep or fd or tool == "rg" or tool == "ag" or tool == "ack"
	local walker = patterned or extra_walkers[tool] or tool == "ls"
	if not walker then return nil end
	local values = (grep and grep_values) or (fd and fd_values) or
		(tool == "rg" and rg_values) or (tool == "tree" and tree_values) or {}
	local positions, roots, depth, base_dir = {}, {}, nil, nil
	local recursive, end_options = tool == "rgrep", false
	local i, offset = start, 2
	while i <= #args do
		local word = args[i]
		if not end_options and word == "--" then
			end_options, i = true, i + 1
		elseif not end_options and #word > 1 and word:sub(1, 1) == "-" then
			local option, value
			option, value, i, offset = option_at(tool, values, args, i, offset)
			if depth_option(tool, option) then
				depth = max_depth(depth, value)
			elseif option == "--help" or option == "--version" or (tool == "rg" and option == "-V") then
				return nil
			elseif fd and (option == "-x" or option == "-X" or option == "--exec" or option == "--exec-batch") then
				break
			elseif fd and (option == "--base-directory" or option == "-C") then
				base_dir = value
			elseif fd and option == "--search-path" then
				roots[#roots + 1] = value
			elseif (tool == "rg" or grep) and (option == "-e" or option == "-f"
				or option == "--regexp" or option == "--file" or option == "--files") then
				patterned = false
			elseif option == "--recursive" or option == "--dereference-recursive"
				or option == "-R" or (grep and option == "-r") or value == "recurse" then
				recursive = true
			end
		else
			positions[#positions + 1] = word
			i = i + 1
		end
	end
	if (grep or tool == "ls") and not recursive then return nil end
	if #roots == 0 then
		for j = patterned and 2 or 1, #positions do roots[#roots + 1] = positions[j] end
	end
	return roots, depth, #roots == 0, base_dir
end

local function expand_home(path, home)
	for _, prefix in ipairs({ "~", "$HOME", "${HOME}" }) do
		if path == prefix or path:sub(1, #prefix + 1) == prefix .. "/" then
			return home .. path:sub(#prefix + 1)
		end
	end
	return path
end
M.expand_home = expand_home

local function resolve(path, cwd, home, normalize)
	path = expand_home(path, home)
	if path:sub(1, 1) == "/" then return normalize(path) end
	if cwd then return normalize(cwd .. "/" .. path) end
	return nil
end

-- A wildcard uses depth starting at its fixed prefix. Direct named project
-- targets are outside this rule, including named paths containing a wildcard
-- farther down inside that project.
local function required_depth(path, root)
	if path == root then return 0 end
	if path:sub(1, #root + 1) ~= root .. "/" then return nil end
	local tail = path:sub(#root + 2)
	local child = tail:match("^[^/]+")
	if not child or not child:find("[%*%?%[]") then return nil end
	if tail:find("**", 1, true) then return math.huge end
	local _, separators = tail:gsub("/", "")
	return separators + 1
end

local function room_at(path, home)
	if not path then return nil end
	local used = required_depth(path, home .. "/Code") or required_depth(path, home)
	return used and 2 - used or nil
end

-- How many components root lies above anchor, when it is anchor or an ancestor.
local function levels_above(anchor, root)
	if root ~= anchor and root ~= "/" and anchor:sub(1, #root + 1) ~= root .. "/" then return nil end
	local _, below = anchor:gsub("[^/]+", "")
	local _, above = root:gsub("[^/]+", "")
	return below - above
end

-- The glob command's own walks (glob_plan.lua) spend the same two-level cap
-- from home and Code, counted from wherever they start above it. A walk one
-- component at a time spends a level per wildcard component (a literal one is
-- a lookup, and -i follows only matching names); otherwise every component
-- below the anchor is a level. Words here
-- keep quoted | and ( intact, so the store and wide rules are rechecked too,
-- reported as "store: " and "wide: ".
local function glob_reason(words, k, cwd, home, normalize)
	local function expand(word) return expand_home(word, home) end
	for _, walk in ipairs(glob.invocation(words, k, expand)) do
		local root = resolve(walk.root, cwd, home, normalize)
		local kind, wide
		if root then kind, wide = glob.too_wide(walk, root) end
		if kind then return kind .. ": " .. wide end
		for _, anchor in ipairs({ home, home .. "/Code" }) do
			local above = root and levels_above(anchor, root)
			local levels
			if above and walk.components then
				levels = 0
				for i, component in ipairs(walk.components) do
					if component.wildcard and i - 1 >= above then levels = levels + 1 end
				end
			elseif above then
				levels = walk.depth and walk.depth - above or math.huge
			end
			if levels and levels > 2 then
				return "glob " .. walk.pattern .. " over " .. anchor
			end
		end
	end
	return nil
end

local function command_name(word)
	return word and (word:match("([^/]+)$") or word) or ""
end

-- Read shell words without evaluating shell text. Track only separators and
-- literal quote/escape boundaries. The shell wrapper independently checks the
-- paths actually passed to the process, including resolved symlinks.
local function shell_commands(text, check)
	local words, parts, quote, active, piped = {}, {}, nil, false, false
	local i = 1
	local function push()
		if active then words[#words + 1] = table.concat(parts) end
		parts, active = {}, false
	end
	while i <= #text do
		local c = text:sub(i, i)
		if c == "\\" and quote ~= "'" then
			local next_char = text:sub(i + 1, i + 1)
			if next_char ~= "\n" then parts[#parts + 1], active = next_char, true end
			i = i + 1
		elseif quote then
			if c == quote then quote = nil
			else parts[#parts + 1] = c end
		elseif c == "'" or c == '"' then
			quote, active = c, true
		elseif c:match("[|;&\n]") then
			push()
			local reason = check(words, piped)
			if reason then return reason end
			local doubled = c == text:sub(i + 1, i + 1)
			piped = c == "|" and not doubled
			if doubled then i = i + 1 end
			words = {}
		elseif c == "#" and not active then
			i = (text:find("\n", i, true) or (#text + 1)) - 1
		elseif c:match("%s") then
			push()
		else
			parts[#parts + 1], active = c, true
		end
		i = i + 1
	end
	push()
	return check(words, piped)
end

local prefixes = set("command exec env sudo doas time glob expand noglob if then elif else do ! { (")
local shells = set("bash sh zsh dash ksh fish")

function M.check_command(text, cwd, home, normalize, nesting)
	if not home or home == "" or home == "/" then return nil end
	home = normalize(home)
	cwd = cwd ~= "" and cwd or nil
	nesting = nesting or 0
	return shell_commands(text, function(words, piped)
		local k = 1
		local tool = command_name(words[k])
		while prefixes[tool] or (words[k] and words[k]:match("^[%a_][%w_]*=")) do
			if tool == "glob" then
				local reason = glob_reason(words, k, cwd, home, normalize)
				if reason then return reason end
				local _, first = glob.leading_options(words, k)
				k = first - 1
			end
			k = k + 1
			tool = command_name(words[k])
		end
		if tool == "cd" or tool == "pushd" then
			cwd = resolve(words[k + 1] or "~", cwd, home, normalize)
			return nil
		end
		if nesting < 4 and (shells[tool] or tool == "ssh" or tool == "nix" or tool == "nix-shell") then
			for j = k + 1, #words do
				if words[j] == "-c" or words[j] == "--command" or words[j] == "--run" then
					local nested = table.concat(words, " ", j + 1)
					return M.check_command(nested, cwd, home, normalize, nesting + 1)
				end
			end
			if tool == "ssh" and #words == k + 2 then
				return M.check_command(words[k + 2], cwd, home, normalize, nesting + 1)
			end
		end
		local args = {}
		local redirect = false
		for j = k + 1, #words do
			local word = words[j]
			if redirect then
				redirect = false
			elseif word:match("^%d*[<>]+$") then
				redirect = true
			elseif not word:match("^%d*[<>]") then
				args[#args + 1] = word
			end
		end
		local roots, depth, implicit, base_dir = M.arguments(tool, args)
		if not roots then return nil end
		if implicit then
			if tool == "rg" and piped then return nil end
			roots[1] = "."
		end
		local base = base_dir and resolve(base_dir, cwd, home, normalize) or cwd
		for _, root in ipairs(roots) do
			local path = resolve(root, base, home, normalize)
			local room = room_at(path, home)
			if room and (not depth or depth > room) then return tool .. " over " .. path end
		end
		return nil
	end)
end

function M.check_tool(path, pattern, cwd, home, normalize)
	if not home or home == "" or home == "/" then return nil end
	home = normalize(home)
	cwd = cwd ~= "" and cwd or nil
	local target = resolve(path ~= "" and path or ".", cwd, home, normalize)
	if room_at(target, home) then return "tool search over " .. target end
	if pattern and pattern ~= "" then
		local match = resolve(pattern, target, home, normalize)
		if room_at(match, home) then return "tool pattern over " .. match end
	end
	return nil
end

-- Called by bin/rg only after an actual argv root resolves to home or Code.
if arg and arg[0] and arg[0]:match("search_walk%.lua$") then
	local _, depth = M.arguments(arg[1], arg, 2)
	if depth and depth <= 2 then print(depth) end
end
return M
