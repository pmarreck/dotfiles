-- glob_plan.lua: the directory walk the glob command makes, for the search guards
-- (nix_store_search.lua and search_walk.lua).
--
-- With shell globbing off (set -f), glob expands patterns itself, starting at
-- each pattern's literal directory prefix. Since r20 it lists only the folder
-- above each wildcard component and looks up literal components, when the
-- rest of the pattern is simple enough (component_walk.zig's supported()).
-- Otherwise (**, regex:, %r{...}, groups, escapes, odd bracket shapes) it
-- lists every folder down to one level per remaining component, or without
-- limit for **, regex, %r{...} and a group spanning a slash. -i among glob's
-- leading options leaves no literal prefix, so the walk starts at / or the
-- current directory, and makes every component a listing. Options after the
-- command belong to it. Hidden and gitignored directories are pruned. This
-- mirrors pmarreck/glob r20 (src/traversal.zig plan(), src/component_walk.zig
-- supported(), and isPattern() and option parsing in src/main.zig); change it
-- when they change.

local M = {}

local function set(list)
	local s = {}
	for _, v in ipairs(list) do s[v] = true end
	return s
end

-- glob's own options, read only before the command or first pattern.
M.OPTIONS = set {
	"-i", "--ignore-case", "--hidden", "--dotglob", "--dotfiles", "--gitignore", "--gitignored",
	"--all", "--mute", "--batch", "--dry-run", "--debug", "--double-quote", "-n", "-0",
}

-- The arguments glob expands; every other argument passes through unread.
function M.is_pattern(word)
	if word:sub(1, 5) == "glob:" or word:sub(1, 6) == "regex:" or word:find("%r", 1, true) then
		return true
	end
	return word:find("[%*%?%[]") ~= nil or word:find("[%+@!]%(") ~= nil
end

-- The closing brace of the group opened at open, and its top-level commas.
local function group_at(word, open)
	local depth, commas = 0, {}
	for i = open, #word do
		local c = word:sub(i, i)
		if c == "{" then
			depth = depth + 1
		elseif c == "}" then
			depth = depth - 1
			if depth == 0 then return i, commas end
		elseif c == "," and depth == 1 then
			commas[#commas + 1] = i
		end
	end
	return nil, commas
end

-- Brace alternatives, expanded before matching as glob and the shell both do:
-- {a,b}, nested groups, and literal braces otherwise (a group without a
-- top-level comma, an unclosed one, or a %r{...} regex excerpt). Returns nil
-- past LIMIT alternatives.
local LIMIT = 256
function M.braces(word, out)
	out = out or {}
	local from = 1
	while true do
		local open = word:find("{", from, true)
		if not open then
			out[#out + 1] = word
			return #out <= LIMIT and out or nil
		end
		local close, commas = group_at(word, open)
		if word:sub(open - 2, open - 1) == "%r" then
			from = (close or open) + 1
		elseif close and #commas > 0 then
			local head, tail, start = word:sub(1, open - 1), word:sub(close + 1), open + 1
			commas[#commas + 1] = close
			for _, stop in ipairs(commas) do
				if not M.braces(head .. word:sub(start, stop - 1) .. tail, out) then return nil end
				start = stop + 1
			end
			return out
		else
			from = open + 1
		end
	end
end

-- component_walk.zig's supported(): the rest of a pattern that glob walks one
-- component at a time.
local function supported(rest)
	if rest == "" or rest:find("[%%\\(]") or rest:find("**", 1, true) then return false end
	local in_class = false
	for i = 1, #rest do
		local c, next_char = rest:sub(i, i), rest:sub(i + 1, i + 1)
		if c == "[" then
			if in_class or next_char == "]" then return false end
			if next_char:match("[!^]") and rest:sub(i + 2, i + 2) == "]" then return false end
			in_class = true
		elseif c == "]" then
			in_class = false
		elseif c == "/" and in_class then
			return false
		end
	end
	for part in (rest .. "/"):gmatch("([^/]*)/") do
		if part == "" or part == "." or part == ".." then return false end
	end
	return true
end

-- One pattern's walk: the root directory as written ("." when relative), the
-- deepest level listed below it (nil: no limit), and, when glob walks it one
-- component at a time, those components: { text, listed (glob lists the
-- folder above it), wildcard }.
function M.plan(source, ignore_case)
	if source:sub(1, 6) == "regex:" then return ".", nil end
	local pattern = source:sub(1, 5) == "glob:" and source:sub(6) or source
	local special = pattern:find("[%*%?%[%%{\\%+@!%(]") or (#pattern + 1)
	local slash = (ignore_case and "" or pattern:sub(1, special - 1)):match(".*()/")
	local prefix = ""
	if slash then
		prefix = pattern:sub(1, slash == 1 and 1 or slash - 1)
	elseif pattern:sub(1, 1) == "/" then
		prefix = "/"
	elseif pattern:sub(1, 2) == "./" then
		prefix = "."
	end
	local rest = prefix == "" and pattern or (pattern:sub(#prefix + 1):gsub("^/+", ""))
	local root = prefix == "" and "." or prefix
	if pattern:find("**", 1, true) or pattern:find("%", 1, true)
		or (rest:find("(", 1, true) and rest:find("/", 1, true)) then
		return root, nil
	end
	local _, slashes = rest:gsub("/", "")
	if not supported(rest) then return root, slashes + 1 end
	local components = {}
	for part in rest:gmatch("[^/]+") do
		local wildcard = part:find("[%*%?%[]") ~= nil
		components[#components + 1] = { text = part, wildcard = wildcard, listed = wildcard or ignore_case }
	end
	return root, slashes + 1, components
end

-- This pattern component can match name (case-insensitively under -i). A
-- bracket expression is assumed to.
function M.could_match(component, name, ignore_case)
	if not component:find("[%*%?%[]") then
		return component == name or (ignore_case and component:lower() == name:lower())
	end
	if component:find("[", 1, true) then return true end
	local pattern = component:gsub("[%^%$%(%)%%%.%]%+%-]", "%%%0"):gsub("%*", ".*"):gsub("%?", ".")
	if ignore_case then return name:lower():match("^" .. pattern:lower() .. "$") ~= nil end
	return name:match("^" .. pattern .. "$") ~= nil
end

local STORE, LINKS = { "nix", "store" }, { "nix", "store", ".links" }
-- These path components can name /nix/store or its .links directory.
function M.store_parent(parents, ignore_case)
	for _, dir in ipairs({ STORE, LINKS }) do
		if #parents == #dir then
			local all = true
			for i, name in ipairs(dir) do
				if not M.could_match(parents[i], name, ignore_case) then all = false end
			end
			if all then return true end
		end
	end
	return false
end

-- glob's options before the command or first pattern: whether -i is among
-- them, and the index of the first word after them. A leading -- ends them.
function M.leading_options(words, k)
	local ignore_case, j = false, k + 1
	while words[j] do
		local word = words[j]
		if word == "--" then return ignore_case, j + 1 end
		if not M.OPTIONS[word] then break end
		if word == "-i" or word == "--ignore-case" then ignore_case = true end
		j = j + 1
	end
	return ignore_case, j
end

local function components(p)
	local _, n = p:gsub("[^/]+", "")
	return n
end

-- A walk from root to depth levels (nil: no limit) lists dir's entries.
local function lists(root, depth, dir)
	if root ~= dir and root ~= "/" and dir:sub(1, #root + 1) ~= root .. "/" then return false end
	return depth == nil or depth > components(dir) - components(root)
end

-- Why one walk, from its absolute normalized root, is too wide: it lists the
-- store directory ("store"), or has no depth limit from / or a top-level
-- directory ("wide"). The home cap is search_walk.lua's.
function M.too_wide(walk, root)
	if walk.components then
		local parents = {}
		for part in root:gmatch("[^/]+") do parents[#parents + 1] = part end
		for _, component in ipairs(walk.components) do
			if component.listed and M.store_parent(parents, walk.ignore_case) then
				return "store", "glob " .. walk.pattern .. " reading the store directory from " .. root
			end
			parents[#parents + 1] = component.text
		end
		return nil
	end
	if lists(root, walk.depth, "/nix/store") or lists(root, walk.depth, "/nix/store/.links") then
		return "store", "glob " .. walk.pattern .. " reading the store directory from " .. root
	end
	if walk.depth == nil and components(root) <= 1 then
		return "wide", "glob " .. walk.pattern .. " with no depth limit from " .. root
	end
	return nil
end

-- The walks of one glob command whose name is words[k]. expand, if given,
-- first applies the calling shell's expansions (such as ~) to each word.
function M.invocation(words, k, expand)
	local ignore_case, first = M.leading_options(words, k)
	local walks = {}
	for j = first, #words do
		local word = expand and expand(words[j]) or words[j]
		local alternatives = M.braces(word)
		if not alternatives then
			-- Too many alternatives to check one by one: assume the widest walk.
			walks[#walks + 1] = { pattern = word .. " (too many brace alternatives)", root = "/" }
		else
			for _, alternative in ipairs(alternatives) do
				if M.is_pattern(alternative) then
					local root, depth, components = M.plan(alternative, ignore_case)
					walks[#walks + 1] = { pattern = alternative, root = root, depth = depth,
						components = components, ignore_case = ignore_case }
				end
			end
		end
	end
	return walks
end

return M
