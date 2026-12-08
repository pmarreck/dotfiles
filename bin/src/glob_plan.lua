-- glob_plan.lua: the directory walk the glob command makes, for the search guards
-- (nix_store_search.lua and search_walk.lua).
--
-- With shell globbing off (set -f), glob expands patterns itself. It walks from
-- each pattern's literal directory prefix and lists entries down to one level
-- per remaining component, whichever of them are literal. **, regex:, %r{...}
-- and an extglob group spanning a slash have no depth limit. -i, anywhere in
-- glob's arguments, leaves no literal prefix, so the walk starts at / or the
-- current directory. Hidden and gitignored directories are pruned; nothing else
-- narrows the walk. This mirrors plan() in pmarreck/glob's src/traversal.zig and
-- isPattern() in its src/main.zig; change it when they change.

local M = {}

local function set(list)
	local s = {}
	for _, v in ipairs(list) do s[v] = true end
	return s
end

-- glob reads these options wherever they appear in its arguments.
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

-- One pattern's walk: the root directory as written ("." when relative), and
-- the deepest level listed below it, or nil when there is no limit.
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
	return root, slashes + 1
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
	local ignore_case = false
	for j = k + 1, #words do
		if words[j] == "-i" or words[j] == "--ignore-case" then ignore_case = true end
	end
	local walks = {}
	for j = k + 1, #words do
		local word = expand and expand(words[j]) or words[j]
		local alternatives = M.braces(word)
		if not alternatives then
			-- Too many alternatives to check one by one: assume the widest walk.
			walks[#walks + 1] = { pattern = word .. " (too many brace alternatives)", root = "/" }
		else
			for _, alternative in ipairs(alternatives) do
				if M.is_pattern(alternative) then
					local root, depth = M.plan(alternative, ignore_case)
					walks[#walks + 1] = { pattern = alternative, root = root, depth = depth }
				end
			end
		end
	end
	return walks
end

return M
