-- grep_pattern_mask.lua: mask quoted regex patterns in simple grep/rg stages
-- before nix_store_search.lua scans for store globs and directory walks.
--
-- File operands, redirects, flags, and surrounding commands stay untouched in
-- the returned line so actual /nix/store paths and globs are still checked.

local M = {}

local function set(list)
	local s = {}
	for _, v in ipairs(list) do s[v] = true end
	return s
end

local GREPS = set { "grep", "egrep", "fgrep", "ggrep", "ugrep" }
local GREP_PATTERN_FLAGS = set {
	"--basic-regexp", "--extended-regexp", "--fixed-strings", "--perl-regexp",
	"--ignore-case", "--line-number", "--invert-match", "--only-matching",
	"--quiet", "--silent", "--word-regexp", "--line-regexp", "--recursive", "--dereference-recursive",
	"--text", "--byte-offset", "--initial-tab", "--binary", "--null-data", "--null",
	"--with-filename", "--no-filename", "--no-messages", "--files-with-matches",
	"--files-without-match", "--count",
}
-- rg flags that take no value, so a quoted pattern after them is still the pattern.
-- rg's -r takes a value (--replace), unlike grep's, so the two lists differ.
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
local GREP_SHORT_FLAGS = "^%-[EFGPHabchIilLnoqrRsTUvwxyzZ]+$"
local COUNT_FLAGS = set {
	"-m", "--max-count", "-A", "--after-context", "-B", "--before-context", "-C", "--context",
}
local COUNT_LETTERS = "ABCm"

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

local function flag_sets_recursive(flag)
	if flag == "--recursive" or flag == "--dereference-recursive" then return true end
	if flag:sub(1, 1) == "-" and flag:sub(2, 2) ~= "-" then
		return flag:find("[rR]") ~= nil
	end
	return false
end

-- Only consume flags whose effect on argument positions is known. A long count
-- may carry its value after = (--max-count=1).
local function grep_pattern_start(line, args, long_flags, short_flags, track_recursive)
	local recursive = not track_recursive
	while true do
		local flag, next_arg = line:match("^(%-[^%s]+)%s+()", args)
		if not flag then return args, false, recursive end
		if flag == "-e" or flag == "--regexp" or flag == "--" then return next_arg, true, recursive end
		local long_name = flag:match("^(%-%-[^=]+)=")
		if long_flags[flag] or flag:match(short_flags) then
			if track_recursive and flag_sets_recursive(flag) then recursive = true end
			args = next_arg
		elseif COUNT_FLAGS[flag] then
			args = skip_shell_word(line, next_arg)
			if not args then return nil end
		elseif long_name and COUNT_FLAGS[long_name] then
			args = next_arg
		else
			local kind = count_cluster(flag, short_flags)
			if kind == "attached" then
				if track_recursive and flag_sets_recursive(flag:sub(1, flag:find("[" .. COUNT_LETTERS .. "]") - 1)) then
					recursive = true
				end
				args = next_arg
			elseif kind == "needs-word" then
				if track_recursive and flag_sets_recursive(flag:sub(1, flag:find("[" .. COUNT_LETTERS .. "]") - 1)) then
					recursive = true
				end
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

-- Match a single-quoted pattern, or a double-quoted pattern with no unescaped
-- $ or backtick (no shell expansion and no shell globbing).
local function match_quoted_pattern(line, args)
	local ch = line:sub(args, args)
	if ch == "'" then
		return line:find("^'([^']*)'", args)
	elseif ch == '"' then
		local j = args + 1
		while j <= #line do
			local c = line:sub(j, j)
			if c == "\\" then
				if j == #line then return nil end
				j = j + 2
			elseif c == "$" or c == "\x60" then
				return nil
			elseif c == '"' then
				return args, j, line:sub(args + 1, j - 1)
			else
				j = j + 1
			end
		end
	end
	return nil
end

-- Match one file operand in the tail without masking it.
-- Double-quoted "$VAR/suffix" stays a single word and is allowed when either
-- a literal non-dash prefix precedes $VAR, or the stage cannot reinterpret the
-- pattern as a walked directory (explicit -e/-- or non-recursive grep).
local function match_tail_operand(line, pos, is_redirect, allow_leading_var)
	local ch = line:sub(pos, pos)
	if ch == "'" then
		local _, last, body = line:find("^'([^']*)'", pos)
		if not last then return nil end
		if not is_redirect and (body == "" or body:sub(1, 1) == "-") then return nil end
		return last + 1
	elseif ch == '"' then
		local j = pos + 1
		local first_is_var, saw_var_slash, first_char = false, false, nil
		while j <= #line do
			local c = line:sub(j, j)
			if c == "\\" then
				if j == #line then return nil end
				if first_char == nil then first_char = line:sub(j + 1, j + 1) end
				j = j + 2
			elseif c == "\x60" then
				return nil
			elseif c == "$" then
				local after_var = line:match("^%$[%a_][%w_]*()", j) or line:match("^%${[%a_][%w_]*}()", j)
				if not after_var then return nil end
				if first_char == nil then
					first_char = "$"
					first_is_var = true
					if line:sub(after_var, after_var) == "/" then saw_var_slash = true end
				end
				j = after_var
			elseif c == '"' then
				if j == pos + 1 then return nil end
				if not is_redirect then
					if first_char == "-" then return nil end
					if first_is_var and not (allow_leading_var and saw_var_slash) then return nil end
				end
				return j + 1
			else
				if first_char == nil then first_char = c end
				j = j + 1
			end
		end
		return nil
	end
	if not is_redirect and ch == "-" then return nil end
	return line:match("^[%w_./+@,%-]+()", pos)
end

-- Recognize plain/quoted file operands and simple <, >, >> redirects without
-- masking them. A later option can still change the pattern into a file operand.
local function plain_pattern_tail(line, i, allow_leading_var, in_subshell)
	while true do
		local word = line:match("^%s*()", i)
		if word > #line or after_separator(line, word) then return true end
		if in_subshell and line:sub(word, word) == ")" then return true end

		local redir = line:match("^>>?%s*()", word)
		if not redir then
			local lt_after = line:match("^<()", word)
			if lt_after and not line:sub(lt_after, lt_after):match("[<&>]") then
				redir = line:match("^%s*()", lt_after)
			end
		end
		if not redir and word > i then
			redir = line:match("^%d+>>?%s*()", word)
			if not redir then
				local lt_after = line:match("^%d+<()", word)
				if lt_after and not line:sub(lt_after, lt_after):match("[<&>]") then
					redir = line:match("^%s*()", lt_after)
				end
			end
		end
		if not redir and word == i then return false end

		i = match_tail_operand(line, redir or word, redir ~= nil, allow_leading_var)
		if not i then return false end
	end
end

-- Mask only the quoted pattern in a known grep/rg command form.
local function pattern_range(line, stage, in_subshell)
	local tool, args = line:match("^%s*(%w+)%s+()", stage)
	if not args then return nil end
	local explicit, recursive = false, true
	if tool == "rg" then
		args, explicit, recursive = grep_pattern_start(line, args, RG_PATTERN_FLAGS, RG_SHORT_FLAGS, false)
		if not args then return nil end
	elseif GREPS[tool] then
		args, explicit, recursive = grep_pattern_start(line, args, GREP_PATTERN_FLAGS, GREP_SHORT_FLAGS, true)
		if not args then return nil end
	else
		return nil
	end
	local first, last, pattern = match_quoted_pattern(line, args)
	if not first or (not explicit and pattern:sub(1, 1) == "-") then return nil end

	local allow_leading_var = explicit or not recursive
	if not plain_pattern_tail(line, last + 1, allow_leading_var, in_subshell) then return nil end
	return first, last
end

-- Preserve the rest of the command so actual paths and cwd are checked.
function M.mask_patterns(line)
	local parts, start = {}, 1
	local standalone = true
	local subshell_depth = 0
	local function mask_stage(stage, in_subshell)
		local first, last = pattern_range(line, stage, in_subshell)
		if first then
			parts[#parts + 1] = line:sub(start, first - 1) .. "pattern"
			start = last + 1
		end
		return last
	end
	local quote, i = nil, (mask_stage(1, false) or 0) + 1
	while i <= #line do
		local c = line:sub(i, i)
		if quote == "'" then
			if c == quote then quote = nil end
		elseif c == "\\" then
			if i == #line then return line, false end
			i = i + 1
		elseif c == "\x60" then
			return line, false
		elseif quote == '"' then
			if c == '"' then
				quote = nil
			elseif c == "$" and line:sub(i + 1, i + 1) == "(" then
				return line, false
			end
		elseif c == "'" or c == '"' then
			quote = c
		elseif c == "$" and line:sub(i + 1, i + 1) == "(" then
			subshell_depth = subshell_depth + 1
			standalone = false
			i = mask_stage(i + 2, true) or (i + 1)
		elseif c == "(" then
			standalone = false
		elseif c == ")" then
			if subshell_depth > 0 then
				subshell_depth = subshell_depth - 1
			else
				standalone = false
			end
		elseif c == "|" or c == ";" or c == "&" then
			local next_stage = after_separator(line, i)
			if next_stage then i = mask_stage(next_stage, subshell_depth > 0) or next_stage - 1 end
		end
		i = i + 1
	end
	if quote or subshell_depth > 0 then return line, false end
	if #parts == 0 then return line, standalone end
	parts[#parts + 1] = line:sub(start)
	return table.concat(parts), standalone
end

-- A physical newline can be inside shell syntax. Apply the same pattern
-- recognition to a multi-line command only if every line is self-contained.
function M.mask_pattern_lines(lines, single_line)
	local masked = {}
	for i, line in ipairs(lines) do
		local rewritten, standalone = M.mask_patterns(line)
		if not single_line and not standalone then return lines end
		masked[i] = rewritten
	end
	return masked
end

return M
