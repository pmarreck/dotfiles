-- nix_store_search.lua: decide whether an agent tool call would search the whole
-- Nix store, for bin/block-nix-store-search-hook.
--
-- A recursive walk of /nix/store (hundreds of thousands of entries) saturates the
-- disk for minutes to hours and never finds anything a targeted query cannot:
-- nix path-info, nix eval --raw ...outPath, nix-store --query, or reading inside
-- one resolved store path. bin/rg guards rg, find, fd and bfs on PATH, but agent
-- runtimes bypass PATH: Claude Code's Bash tool defines its own find and grep
-- functions that run a bundled bfs and grep, and its Grep and Glob tools use a
-- bundled ripgrep. This check reads the request itself, so it covers all of them.
--
-- Usage (exit 1 and one reason line when the call would search the store, exit 0
-- silently when it would not, exit 2 on a usage error):
--   luajit nix_store_search.lua command [CWD] < COMMAND_TEXT
--   luajit nix_store_search.lua grep PATH [CWD]
--   luajit nix_store_search.lua glob PATH PATTERN [CWD]
--
-- Parsing is shallow on purpose, like block-rm-hook: separators split commands
-- regardless of quoting, so a search inside `ssh h '...'` or `bash -c "..."` is
-- seen; a mention in quoted prose (a commit message) can be a false positive.
-- Quoted words stay checked because the commands that evaluate a string are an
-- open set: sh -c, ssh, eval, watch, flock -c, an interpreter's -e or -c (its
-- glob or os.execute), awk's system() and sed's e flag among them (2026-12-10).
-- A simple rg or grep stage's single-quoted pattern is recognized before splitting,
-- including a count glued to short flags (-oEm1) or written as -m, --max-count
-- or --max-count=1, for rg and grep alike. A nix command's quoted DRV^* output
-- selector is not a glob.
--
-- The owner's interactive and login shells run set -f, but bash -c, sh -c and
-- scripts start with globbing on, so a word is still checked as a shell glob.
-- The glob command expands its patterns itself; glob_plan.lua describes the
-- walk each one makes, which must not list the store directory or recurse
-- without limit from / or a top-level directory ("wide: " reasons).

local M = {}
local source = debug.getinfo(1, "S").source:sub(2)
local here = source:match("^(.*)/") or "."
local walk = dofile(here .. "/search_walk.lua")
local glob = dofile(here .. "/glob_plan.lua")

local function set(list)
	local s = {}
	for _, v in ipairs(list) do s[v] = true end
	return s
end

-- Commands that walk the directories they are given.
local WALKERS = set {
	"find", "gfind", "bfs", "fd", "fdfind", "rg", "ag", "ack", "rgrep",
	"du", "gdu", "dust", "ncdu", "tree", "updatedb",
}
-- These walk only with a recursion flag.
local GREPS = set { "grep", "egrep", "fgrep", "ggrep", "ugrep" }
local GREP_PATTERN_FLAGS = set {
	"--basic-regexp", "--extended-regexp", "--fixed-strings", "--perl-regexp",
	"--ignore-case", "--line-number", "--invert-match", "--only-matching",
	"--quiet", "--silent", "--word-regexp", "--line-regexp", "--recursive", "--dereference-recursive",
}
-- rg flags that take no value, so a quoted pattern after them is still the pattern. rg's -r takes a value
-- (--replace), unlike grep's, so the two lists differ.
local RG_PATTERN_FLAGS = set {
	"--invert-match", "--ignore-case", "--smart-case", "--case-sensitive", "--word-regexp", "--line-regexp",
	"--fixed-strings", "--count", "--count-matches", "--files-with-matches", "--files-without-match",
	"--only-matching", "--quiet", "--line-number", "--no-line-number", "--with-filename", "--no-filename",
	"--multiline", "--multiline-dotall", "--pcre2", "--follow", "--null", "--hidden", "--no-ignore",
	"--no-ignore-vcs", "--no-ignore-dot", "--unrestricted", "--no-heading", "--heading", "--vimgrep", "--json",
	"--trim", "--text", "--byte-offset", "--column", "--no-messages", "--search-zip", "--crlf", "--null-data",
	"--passthru", "--stats", "--no-config",
}
local RG_SHORT_FLAGS = "^%-[abciFHIlLnNopPqsSuUvwxz0]+$"
local GREP_SHORT_FLAGS = "^%-[EFGPHhcilLnoqrRsvwx]+$"
-- Options whose next word is their value: a pattern, glob, count or separator, never a directory to walk. A path
-- elsewhere among the words still counts. The lists are per tool: rg's -r, -E and -T take values, while grep's
-- mean recursive, extended regexp and initial tab. Other walkers give their options other meanings again.
local RG_VALUE_OPTIONS = set {
	"-e", "--regexp", "-f", "--file", "-g", "--glob", "--iglob", "-r", "--replace", "-t", "--type", "-T",
	"--type-not", "--type-add", "-m", "--max-count", "-A", "--after-context", "-B", "--before-context", "-C",
	"--context", "-M", "--max-columns", "-j", "--threads", "-E", "--encoding", "--pre", "--pre-glob", "--sort",
	"--sortr", "--color", "--colors", "-d", "--max-depth", "--max-filesize", "--path-separator", "--engine",
	"--context-separator", "--field-match-separator", "--field-context-separator", "--ignore-file",
}
local GREP_VALUE_OPTIONS = set {
	"-e", "--regexp", "-f", "--file", "-m", "--max-count", "-A", "--after-context", "-B", "--before-context",
	"-C", "--context", "--label", "--include", "--exclude", "--exclude-dir", "--exclude-from", "--binary-files",
	"-d", "--directories", "-D", "--devices", "--color", "--colour", "--group-separator",
}
local VALUE_OPTIONS = { rg = RG_VALUE_OPTIONS, grep = GREP_VALUE_OPTIONS, egrep = GREP_VALUE_OPTIONS,
	fgrep = GREP_VALUE_OPTIONS, ggrep = GREP_VALUE_OPTIONS, ugrep = GREP_VALUE_OPTIONS }
-- Options whose argument is a count, not the pattern and not a path. rg and grep
-- share them. rg's -r takes a replacement instead, so it is not here and a quoted
-- word after it is never taken for the pattern.
local COUNT_FLAGS = set {
	"-m", "--max-count", "-A", "--after-context", "-B", "--before-context", "-C", "--context",
}
local COUNT_LETTERS = "ABCm"
-- A heredoc fed to one of these is a script, not data.
local SHELLISH = set {
	"bash", "sh", "zsh", "dash", "ksh", "fish", "ssh", "sudo", "doas", "su",
	"env", "xargs", "nix", "nix-shell",
}
-- The word after one of these names a topic (write-note --tag nix), not a
-- command. Any other option's value still counts, so an omission only blocks.
local TEXT_OPTIONS = set { "--tag", "--subject", "--description", "--title", "--message" }

-- Lexically normalize an absolute path: collapse //, drop ., resolve .., and
-- strip a trailing slash. Relative paths are returned unchanged.
function M.normalize(p)
	if p:sub(1, 1) ~= "/" then return p end
	local parts = {}
	for part in p:gmatch("[^/]+") do
		if part == ".." then
			if #parts > 0 then parts[#parts] = nil end
		elseif part ~= "." then
			parts[#parts + 1] = part
		end
	end
	return "/" .. table.concat(parts, "/")
end

local function is_store_or_parent(dir)
	return dir == "/" or dir == "/nix" or dir == "/nix/store"
end

-- The directory a glob reads first: everything before the globbed component.
local function glob_parent(p)
	local first = p:find("[%*%?%[]")
	if not first then return nil end
	local dir = p:sub(1, first - 1):match("^(.*)/[^/]*$")
	if dir == nil or dir == "" then return "/" end
	return dir
end

-- Walking this absolute path would cover the whole store: /, /nix, /nix/store,
-- the store's .links directory, or a glob whose first globbed component sits
-- directly in one of those (/*, /nix/*, /nix/store/*-foo/lib).
function M.covers_store(p)
	if p:sub(1, 1) ~= "/" then return false end
	p = M.normalize(p)
	if is_store_or_parent(p) then return true end
	if p == "/nix/store/.links" or p:sub(1, 18) == "/nix/store/.links/" then return true end
	local parent = glob_parent(p)
	return parent ~= nil and is_store_or_parent(parent)
end

-- A shell expanding this word reads the whole store directory: a wildcard
-- component whose parent can be /nix/store or its .links directory
-- (/nix/store/*coreutils*/bin, /nix/*/*-hello, /*/*/*, /nix/*/../store/*).
function M.store_glob(p)
	if p:sub(1, 1) ~= "/" then return false end
	local parents = {}
	for part in p:gmatch("[^/]+") do
		if part == ".." then
			parents[#parents] = nil
		elseif part ~= "." then
			if part:find("[%*%?%[]") and glob.store_parent(parents) then
				return true
			end
			parents[#parents + 1] = part
		end
	end
	return false
end

-- Why one walk of the glob command (glob_plan.lua) is too wide, if it is.
local function glob_reason(walk_plan, cwd)
	local root = walk_plan.root
	if root:sub(1, 1) ~= "/" then
		if not cwd then return nil end
		root = cwd .. "/" .. root
	end
	local kind, reason = glob.too_wide(walk_plan, M.normalize(root))
	return kind == "wide" and "wide: " .. reason or reason
end

local function words_of(segment)
	local out = {}
	for w in segment:gmatch("%S+") do
		w = w:gsub("[\"'`\\]", "")
		if w ~= "" then out[#out + 1] = w end
	end
	return out
end

local function base(w) return w:match("([^/]+)$") or w end

-- Remove an unquoted # comment.
local function strip_comment(line)
	local sq, dq = false, false
	for i = 1, #line do
		local c = line:sub(i, i)
		if c == "'" and not dq then sq = not sq
		elseif c == '"' and not sq then dq = not dq
		elseif c == "#" and not sq and not dq and (i == 1 or line:sub(i - 1, i - 1):match("%s")) then
			return line:sub(1, i - 1)
		end
	end
	return line
end

-- Nix names every output of one derivation DRV^*. When the whole word is
-- quoted by a quote that the parsing shell (or one nested shell) opens, the *
-- is Nix syntax rather than a glob, so it is masked before the glob checks.
-- A quoted nix-store operand may also contain a literal ? in the store name.
-- Only a direct command qualifies: ssh hands its words to a remote shell, which
-- parses them again without the local quotes.
local OUTPUT_SELECTOR = "^/nix/store/[%w%+%-%._=]+%.drv%^%*$"
local STORE_NAME = "^/nix/store/%w+%-[%w%+%-%._=%?]+$"
-- These run their arguments directly, without a shell parsing them again.
local EXEC_WRAPPERS = set {
	"timeout", "env", "sudo", "doas", "command", "exec", "time", "nice", "nohup", "stdbuf",
}

-- Accept nix or nix-store directly or after exec wrappers with their options,
-- durations and NAME=value settings. Any other command disqualifies the prefix.
local function runs_nix(prefix, command)
	for w in prefix:gmatch("%S+") do
		local b = base(w)
		if b == command then return true end
		if not (EXEC_WRAPPERS[b] or w:match("^%-") or w:match("^%d+[smhd]?$") or w:match("^[%a_][%w_]*=")) then
			return false
		end
	end
	return false
end

local function mask_output_selectors(text)
	local out, last = {}, 0
	local outer, inner -- the quote open at the top level, and inside it
	local starts = { 1 } -- where the current command starts at each level
	local i = 1
	while i <= #text do
		local c = text:sub(i, i)
		if c == "\\" and outer ~= "'" then
			i = i + 1
		elseif c == "'" or c == '"' then
			local level = (outer == nil and 1) or (outer ~= c and inner == nil and 2) or nil
			local close = level and text:find(c, i + 1, true)
			local word = close and text:sub(i + 1, close - 1)
			if word and word:match(OUTPUT_SELECTOR) and runs_nix(text:sub(starts[level], i - 1), "nix") then
				out[#out + 1] = text:sub(last + 1, close - 2) .. "ALL"
				last, i = close - 1, close
			elseif word and word:find("?", 1, true) and word:match(STORE_NAME)
					and runs_nix(text:sub(starts[level], i - 1), "nix-store") then
				out[#out + 1] = text:sub(last + 1, i) .. word:gsub("%?", "_")
				last, i = close - 1, close
			elseif outer == nil then
				outer, starts[2] = c, i + 1
			elseif outer == c then
				outer, inner = nil, nil
			else
				inner = (inner == nil) and c or nil
			end
		elseif inner == nil and c:match("[;&|(`\n]") then
			starts[outer == nil and 1 or 2] = i + 1
		end
		i = i + 1
	end
	out[#out + 1] = text:sub(last + 1)
	return table.concat(out)
end

-- Skip one shell word. A single-quoted word can contain spaces. The word stays
-- in the line, so a store glob used as that word is still checked later.
local function skip_shell_word(line, i)
	local s = line:match("^%s*()", i)
	if s > #line then return nil end
	local after
	if line:sub(s, s) == "'" then
		local close = line:find("'", s + 1, true)
		if not close then return nil end
		after = close + 1
	else
		after = line:match("^%S+()", s)
		if not after then return nil end
	end
	return line:match("^%s*()", after)
end

-- A short cluster whose value-taking letter carries a count: -oEm1 (the rest of
-- the token) or -m (the next word). Letters before that letter must be known
-- no-value flags. A glob metacharacter in the attached count refuses the mask.
local function count_cluster(flag, short_flags)
	if flag:sub(1, 1) ~= "-" or flag:sub(2, 2) == "-" then return nil end
	local i = 2
	while i <= #flag do
		local c = flag:sub(i, i)
		if COUNT_LETTERS:find(c, 1, true) then
			local rest = flag:sub(1, i - 1)
			if rest ~= "-" and not rest:match(short_flags) then return nil end
			local attached = flag:sub(i + 1)
			if attached:find("[%*%?%[]") then return nil end
			if attached ~= "" then return "attached" end
			return "needs-word"
		end
		i = i + 1
	end
	return nil
end

-- Only consume flags whose effect on argument positions is known. A long count
-- may carry its value after = (--max-count=1). That word stays in the line, and
-- bash globs it whole, so it can never expand into store paths.
local function grep_pattern_start(line, args, long_flags, short_flags)
	while true do
		local flag, next_arg = line:match("^(%-[^%s]+)%s+()", args)
		if not flag then return args, false end
		if flag == "-e" or flag == "--regexp" or flag == "--" then return next_arg, true end
		local long_name = flag:match("^(%-%-[^=]+)=")
		if long_flags[flag] or flag:match(short_flags) then
			args = next_arg
		elseif COUNT_FLAGS[flag] then
			args = skip_shell_word(line, next_arg)
			if not args then return nil end
		elseif long_name and COUNT_FLAGS[long_name] then
			args = next_arg
		else
			local kind = count_cluster(flag, short_flags)
			if kind == "attached" then
				args = next_arg
			elseif kind == "needs-word" then
				args = skip_shell_word(line, next_arg)
				if not args then return nil end
			else
				return nil
			end
		end
	end
end

-- Return the start of the next stage for a literal command separator.
-- Keep the punctuation inside redirects out of the list operators.
local function after_separator(line, i)
	local ch, next_char = line:sub(i, i), line:sub(i + 1, i + 1)
	local prev = line:sub(i - 1, i - 1)
	if ch == "|" then
		if prev ~= ">" then return i + ((next_char == "|" or next_char == "&") and 2 or 1) end
	elseif ch == ";" then
		return i + 1
	elseif ch == "&" then
		if next_char ~= ">" and prev ~= "<" and prev ~= ">" then
			return i + (next_char == "&" and 2 or 1)
		end
	end
end

-- Recognize plain file operands and output redirects without masking them.
-- A later option can still change the pattern into a file operand.
local function plain_pattern_tail(line, i)
	while true do
		local word = line:match("^%s*()", i)
		if word > #line or after_separator(line, word) then return true end

		local output = line:match("^>>?%s*()", word)
		if word > i then output = output or line:match("^%d+>>?%s*()", word) end
		if not output and (word == i or line:sub(word, word) == "-") then return false end

		i = line:match("^[%w_./+@,%-]+()", output or word)
		if not i then return false end
	end
end

-- Mask only the single-quoted pattern in a known command form.
local function pattern_range(line, stage)
	local tool, args = line:match("^%s*(%w+)%s+()", stage)
	if not args then return nil end
	local explicit = false
	if tool == "rg" then
		args, explicit = grep_pattern_start(line, args, RG_PATTERN_FLAGS, RG_SHORT_FLAGS)
		if not args then return nil end
	elseif GREPS[tool] then
		args, explicit = grep_pattern_start(line, args, GREP_PATTERN_FLAGS, GREP_SHORT_FLAGS)
		if not args then return nil end
	else
		return nil
	end
	local first, last, pattern = line:find("^'([^']*)'", args)
	if not first or (not explicit and pattern:sub(1, 1) == "-") then return nil end

	if not plain_pattern_tail(line, last + 1) then return nil end
	return first, last
end

-- Preserve the rest of the command so actual paths and cwd are checked.
local function mask_patterns(line)
	local parts, start = {}, 1
	local standalone = true
	local function mask_stage(stage)
		local first, last = pattern_range(line, stage)
		if first then
			parts[#parts + 1] = line:sub(start, first - 1) .. "pattern"
			start = last + 1
		end
		return last
	end
	local quote, i = nil, (mask_stage(1) or 0) + 1
	while i <= #line do
		local c = line:sub(i, i)
		if quote == "'" then
			if c == quote then quote = nil end
		elseif c == "\\" then
			if i == #line then return line, false end
			i = i + 1
		elseif c == "$" or c == "\x60" then
			-- Do not try to follow shell expansions or nested executable text.
			return line, false
		elseif quote then
			if c == quote then quote = nil end
		elseif c == "'" or c == '"' then
			quote = c
		elseif c == "(" or c == ")" then
			standalone = false
		elseif c == "|" or c == ";" or c == "&" then
			local next_stage = after_separator(line, i)
			if next_stage then i = mask_stage(next_stage) or next_stage - 1 end
		end
		i = i + 1
	end
	if quote then return line, false end
	if #parts == 0 then return line, standalone end
	parts[#parts + 1] = line:sub(start)
	return table.concat(parts), standalone
end

-- A physical newline can be inside shell syntax. Apply the same pattern
-- recognition to a multi-line command only if every line is self-contained.
local function mask_pattern_lines(lines, single_line)
	local masked = {}
	for i, line in ipairs(lines) do
		local rewritten, standalone = mask_patterns(line)
		if not single_line and not standalone then return lines end
		masked[i] = rewritten
	end
	return masked
end

local function recursive_grep(words, k)
	for j = k + 1, #words do
		local a = words[j]
		if a:match("^%-[^%-]*[rR]") or a == "--recursive" or a == "--dereference-recursive"
			or a == "--directories=recurse" or (a == "-d" and words[j + 1] == "recurse") then
			return true
		end
	end
	return false
end

-- One command's words. state.root_cwd is true once a cd moved into a directory
-- that contains the store; state.cwd is the working directory, when known.
local function check_words(words, state)
	for k, w in ipairs(words) do
		local dir = (w == "cd" or w == "pushd") and state.expand(words[k + 1] or "~")
		if dir and dir:sub(1, 1) == "/" then
			state.root_cwd = M.covers_store(dir)
			state.cwd = M.normalize(dir)
		elseif dir then
			state.cwd = (state.cwd and not dir:find("[$`]") and dir ~= "-")
				and M.normalize(state.cwd .. "/" .. dir) or nil
		end
	end
	for k, w in ipairs(words) do
		if base(w) == "glob" then
			for _, walk_plan in ipairs(glob.invocation(words, k, state.expand)) do
				local reason = glob_reason(walk_plan, state.cwd)
				if reason then return reason end
			end
		end
	end
	for _, w in ipairs(words) do
		for _, alternative in ipairs(glob.braces(w) or { w }) do
			if M.store_glob(alternative) then return "a glob over the store directory (" .. w .. ")" end
		end
	end
	for k, w in ipairs(words) do
		local b = base(w)
		local walker = WALKERS[b] or (GREPS[b] and recursive_grep(words, k))
		if not walker and b == "ls" then
			local recursive, dir_only = false, false
			for j = k + 1, #words do
				local a = words[j]
				if a:match("^%-[^%-]*R") or a == "--recursive" then recursive = true end
				if a:match("^%-[^%-]*d") or a == "--directory" then dir_only = true end
			end
			if recursive then
				walker = true
			elseif not dir_only then
				for j = k + 1, #words do
					local n = M.normalize(words[j])
					if n == "/nix/store" or n == "/nix/store/.links" then
						return "a listing of the whole store directory (ls " .. words[j] .. ")"
					end
				end
			end
		end
		if walker then
			for j = k + 1, #words do
				local value = VALUE_OPTIONS[b] and VALUE_OPTIONS[b][words[j - 1]]
				if not value and M.covers_store(words[j]) then return b .. " over " .. words[j] end
			end
			if state.root_cwd then return b .. " run from a directory that contains the store" end
		end
	end
	return nil
end

function M.check_command(text, cwd)
	local home = os.getenv("HOME")
	local state = {
		root_cwd = cwd ~= nil and cwd ~= "" and M.covers_store(cwd),
		cwd = cwd ~= nil and cwd:sub(1, 1) == "/" and M.normalize(cwd) or nil,
		expand = function(word)
			if not home or home == "" or home == "/" then return word end
			return walk.expand_home(word, M.normalize(home))
		end,
	}
	local lines = {}
	for line in (text .. "\n"):gmatch("([^\n]*)\n") do lines[#lines + 1] = line end
	local scripts, heredoc = {}, false
	local i = 1
	while i <= #lines do
		local line = strip_comment(lines[i])
		scripts[#scripts + 1] = line
		local marker = line:match("<<%-?%s*['\"]?([%w_]+)['\"]?")
		if marker then
			heredoc = true
			local feeds_shell = false
			local words = words_of(line)
			for k, w in ipairs(words) do
				if SHELLISH[base(w)] and not TEXT_OPTIONS[words[k - 1]] then feeds_shell = true end
			end
			i = i + 1
			while i <= #lines and (lines[i]:gsub("^\t+", "")) ~= marker do
				if feeds_shell then scripts[#scripts + 1] = strip_comment(lines[i]) end
				i = i + 1
			end
		end
		i = i + 1
	end
	local single_line = not text:gsub("\n$", ""):find("\n", 1, true)
	-- Masked as one text, so a quote opened on an earlier line is still open.
	local selected = {}
	for line in (mask_output_selectors(table.concat(scripts, "\n")) .. "\n"):gmatch("([^\n]*)\n") do
		selected[#selected + 1] = line
	end
	local scanned = (heredoc and not single_line) and selected or mask_pattern_lines(selected, single_line)
	for _, line in ipairs(scanned) do
		for segment in (line:gsub("[;&|()`]", "\n") .. "\n"):gmatch("([^\n]*)\n") do
			local reason = check_words(words_of(segment), state)
			if reason then return reason end
		end
	end
	return nil, walk.check_command(table.concat(scripts, "\n"), cwd, os.getenv("HOME"), M.normalize)
end

-- Claude Code's Grep tool searches PATH (default: the session cwd).
function M.check_grep(path, cwd)
	local p = (path ~= nil and path ~= "") and path or cwd
	if p and M.covers_store(p) then return "the Grep tool over " .. p end
	return nil
end

-- Claude Code's Glob tool matches PATTERN under PATH (default: the session cwd).
-- It walks PATH whatever the pattern, and an absolute pattern from its literal
-- prefix, so both are checked.
function M.check_glob(path, pattern, cwd)
	local p = (path ~= nil and path ~= "") and path or cwd
	if p and M.covers_store(p) then return "the Glob tool over " .. p end
	pattern = pattern or ""
	local target = pattern:sub(1, 1) == "/" and pattern or (p and (p .. "/" .. pattern)) or nil
	if target and M.covers_store(target) then return "the Glob tool matching " .. target end
	return nil
end

local function main(argv)
	local mode = argv[1]
	local reason, home_reason
	if mode == "command" then
		reason, home_reason = M.check_command(io.read("*a"), argv[2])
	elseif mode == "grep" then
		reason = M.check_grep(argv[2], argv[3])
		home_reason = walk.check_tool(argv[2], nil, argv[3], os.getenv("HOME"), M.normalize)
	elseif mode == "glob" then
		reason = M.check_glob(argv[2], argv[3], argv[4])
		home_reason = walk.check_tool(argv[2], argv[3], argv[4], os.getenv("HOME"), M.normalize)
	else
		io.stderr:write("usage: nix_store_search.lua command [CWD] | grep PATH [CWD] | glob PATH PATTERN [CWD]\n")
		os.exit(2)
	end
	if reason then
		print(reason)
		os.exit(1)
	elseif home_reason then
		-- search_walk.lua's glob check also reports store and wide walks.
		if home_reason:sub(1, 7) == "store: " then
			print(home_reason:sub(8))
		elseif home_reason:sub(1, 6) == "wide: " then
			print(home_reason)
		else
			print("home: " .. home_reason)
		end
		os.exit(1)
	end
	os.exit(0)
end

if arg and arg[0] and arg[0]:match("nix_store_search%.lua$") then main(arg) end
return M
