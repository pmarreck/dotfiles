-- Post-filter for shellcheck findings on ad-hoc Bash commands.
--
-- Reads shellcheck `-f json1` output on stdin; the original command text comes
-- in via the CMD_TEXT env var (never argv, so nothing leaks into `ps`).
--
-- The design point: we do NOT parse shell grammar. shellcheck already did, and
-- hands us exact line/column coordinates. We only classify the single token at
-- a coordinate — "read the word after this offset" — which is why the
-- /dev/null exception costs a few lines instead of a parser.

local json = io.read("*a") or ""
local cmd = os.getenv("CMD_TEXT") or ""

-- Split the command so a reported coordinate can be inspected.
local lines = {}
for l in (cmd .. "\n"):gmatch("([^\n]*)\n") do
	lines[#lines + 1] = l
end

-- ── Exception predicates ───────────────────────────────────────────────────
-- Each receives (line_text, column) and returns true to EXEMPT the finding.
-- Failing to classify must NOT exempt: an unrecognized shape keeps the error.
local exceptions = {}

-- `consumer < /dev/null` is the deliberate detach-stdin idiom, not a bug.
-- dotfiles' pre-push-gate depends on it (it was the fix for a SIGTTIN hang),
-- and SC2259 does not exempt it on its own.
function exceptions.allow_devnull(line, col)
	if not line or not col then return false end
	local tail = line:sub(col)
	local target = tail:match("^%s*<%s*([^%s;|&)]+)")
	return target == "/dev/null"
end

-- ── Rule table — add a line per gotcha as we meet them ─────────────────────
-- action: "block" stops execution (exit 2); "warn" prints and allows.
local rules = {
	[2259] = {
		action = "block",
		exception = "allow_devnull",
		hint = "A pipe AND an input redirect on the same command: the redirect WINS and the "
			.. "piped data is silently discarded. If you meant to detach stdin, say `< /dev/null` "
			.. "explicitly. To supply both data and a password, use `sudo -A` with SUDO_ASKPASS "
			.. "so stdin stays free, or pass the data via argv.",
	},
	[2024] = {
		action = "warn",
		exception = "",
		hint = "`sudo cmd > file` runs the REDIRECT as you, not as root, so it fails on a "
			.. "root-owned path. Use `sudo tee file` or `sudo sh -c '...'`.",
	},
}

-- ── Minimal json1 extraction (no jq in the hot path; hook budget is 2s) ────
local blocked, warned = {}, {}
for entry in json:gmatch("{[^{}]*}") do
	local code = tonumber(entry:match('"code"%s*:%s*(%d+)'))
	local line = tonumber(entry:match('"line"%s*:%s*(%d+)'))
	local col = tonumber(entry:match('"column"%s*:%s*(%d+)'))
	local rule = code and rules[code]
	if rule then
		local exempt = false
		if rule.exception ~= "" and exceptions[rule.exception] then
			local ok, res = pcall(exceptions[rule.exception], lines[line], col)
			exempt = ok and res == true
		end
		if not exempt then
			local rec = { code = code, line = line, hint = rule.hint, src = lines[line] }
			if rule.action == "block" then
				blocked[#blocked + 1] = rec
			else
				warned[#warned + 1] = rec
			end
		end
	end
end

local function emit(list, label)
	for _, r in ipairs(list) do
		io.stderr:write(string.format("%s SC%d: %s\n", label, r.code, r.hint))
		if r.src then
			io.stderr:write("    " .. (r.src:gsub("^%s+", "")) .. "\n")
		end
	end
end

if #warned+#blocked>0 then
	pcall(function()
		local events = dofile(os.getenv("HOME").."/dotfiles/bin/src/gate_events.lua")
		for outcome, findings in pairs({advisory=warned, blocked=blocked}) do
			for _, f in ipairs(findings) do
				events.record("shellcheck",outcome,{construct="SC"..f.code,line=f.line})
			end
		end
	end)
end
emit(warned, "shellcheck-gate WARNING —")
if #blocked > 0 then
	io.stderr:write("BLOCKED by shellcheck-gate —\n")
	emit(blocked, " ")
	os.exit(2)
end
os.exit(0)
