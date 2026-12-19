-- Command-line parsing for zst. It follows zstd's own option grammar (programs/zstdcli.c, zstd 1.5.7) so that zst
-- separates options from inputs exactly as zstd would, finds the few options it acts on itself, and can hand the
-- rest to zstd in a normalized form. zst_test checks these tables against the installed zstd's -H listing.
local M = {}

local function set(list)
	local s = {}
	for _, v in ipairs(list) do s[v] = true end
	return s
end

-- Short letters that take an attached number: digits, then optionally K, M or G, then i, then B (readU32FromChar).
M.NUMBER = set({ "T", "M", "B", "e", "i", "s", "P" })
-- Short letters whose value follows '=' or is the next argument (NEXT_FIELD).
M.VALUE = set({ "o", "D" })
-- Short letters that are plain flags. -p is a flag unless digits follow it.
M.FLAG = set({ "z", "d", "c", "f", "v", "q", "k", "C", "t", "l", "r", "n", "S", "b", "p", "h", "H", "V" })
-- Long options whose value follows '=' or is the next argument.
M.LONG_VALUE = set({
	"threads", "memlimit", "memory", "memlimit-decompress", "block-size", "split", "jobsize", "maxdict", "dictID",
	"stream-size", "target-compressed-block-size", "size-hint", "output-dir-flat", "auto-threads",
	"output-dir-mirror", "trace", "patch-from", "patch-apply", "filelist",
})
-- zstd options that choose an operation zst leaves entirely to zstd.
local OTHER_OPERATION = { t = "test", l = "list", b = "bench", ["--test"] = "test", ["--list"] = "list" }
-- Options that name inputs or outputs zst would have to reinterpret for directories and archives.
M.ONLY_ZSTD = set({ "filelist", "output-dir-flat", "output-dir-mirror" })
-- Long options zst records in its own fields instead of forwarding.
local HANDLED_LONG = set({
	"--help", "--about", "--self-test", "--compress", "--decompress", "--uncompress", "--stdout", "--force", "--keep",
	"--rm", "--preserve-quarantine",
})
-- Long options only zst knows, which never reach zstd.
local ZST_ONLY = set({ "--preserve-quarantine" })

-- Length of the number at position i of s (readU32FromChar), which may be zero.
local function number_length(s, i)
	local j = i
	while s:sub(j, j):match("%d") do j = j + 1 end
	if s:sub(j, j):match("[KMG]") then
		j = j + 1
		if s:sub(j, j) == "i" then j = j + 1 end
		if s:sub(j, j) == "B" then j = j + 1 end
	end
	return j - i
end

-- Parse an argument list. Returns a table, or nil and an error message:
--   inputs         paths and "-" in order
--   operation      "compress" or "decompress" when chosen explicitly (the last choice wins, as in zstd)
--   zstd_only      the name of an operation zst passes to zstd unchanged (test, list, bench, train, version, patch)
--   help, about, self_test
--   stdout, output, force, remove (nil, or the last of --rm and -k), recursive, verbosity (zstd's display level)
--   options        every other option, normalized (-o, -D and long values joined with '='), in order
--   only_zstd      names of ONLY_ZSTD options that appeared
--   preserve_quarantine
--   zstd_args      args without zst's own options, for handing the whole command to zstd
function M.parse(args)
	local r = { inputs = {}, options = {}, only_zstd = {}, verbosity = 2, zstd_args = {} }
	local dropped = {}
	local function operation(name)
		if name == "decompress" and r.zstd_only == "bench" then return end -- -b -d benchmarks decoding
		if name == "compress" or name == "decompress" then
			r.operation, r.zstd_only = name, nil
		else
			r.operation, r.zstd_only = nil, name
		end
	end
	local i, only_inputs = 1, false
	local function take_value(option, rest)
		if rest ~= "" then
			if rest:sub(1, 1) ~= "=" then return nil end
			return rest:sub(2)
		end
		i = i + 1
		local value = args[i]
		if value == nil then return nil, "missing argument for " .. option end
		if value:sub(1, 1) == "-" then
			return nil, "the argument for " .. option .. " cannot start with '-' (write " .. option .. "=VALUE)"
		end
		return value
	end
	while i <= #args do
		local a = args[i]
		if not only_inputs and ZST_ONLY[a] then dropped[i] = true end
		if only_inputs or a == "-" or a:sub(1, 1) ~= "-" then
			r.inputs[#r.inputs + 1] = a
		elseif a == "--" then
			only_inputs = true
		elseif a:sub(1, 2) == "--" then
			local name, value = a:match("^%-%-([^=]+)=(.*)$")
			name = name or a:sub(3)
			if M.LONG_VALUE[name] and value == nil then
				local err
				value, err = take_value(a, "")
				if not value then return nil, err end
			end
			if M.ONLY_ZSTD[name] then r.only_zstd[#r.only_zstd + 1] = "--" .. name end
			if a == "--help" then r.help = true
			elseif a == "--about" then r.about = true
			elseif a == "--self-test" then r.self_test = true
			elseif a == "--version" then operation("version")
			elseif a == "--compress" then operation("compress")
			elseif a == "--decompress" or a == "--uncompress" then operation("decompress")
			elseif OTHER_OPERATION[a] then operation(OTHER_OPERATION[a])
			elseif name:match("^train") then operation("train")
			elseif name == "patch-apply" then operation("patch")
			elseif a == "--stdout" then r.stdout = true
			elseif a == "--force" then r.force = true
			elseif a == "--keep" then r.remove = false
			elseif a == "--rm" then r.remove = true
			elseif a == "--verbose" then r.verbosity = r.verbosity + 1
			elseif a == "--quiet" then r.verbosity = r.verbosity - 1
			elseif a == "--preserve-quarantine" then r.preserve_quarantine = true
			end
			if not HANDLED_LONG[a] then r.options[#r.options + 1] = value and ("--" .. name .. "=" .. value) or a end
		else
			local j = 2
			while j <= #a do
				local c = a:sub(j, j)
				if c:match("%d") then
					local n = number_length(a, j)
					r.options[#r.options + 1] = "-" .. a:sub(j, j + n - 1)
					j = j + n
				elseif M.NUMBER[c] or (c == "p" and a:sub(j + 1, j + 1):match("%d")) then
					local n = number_length(a, j + 1)
					r.options[#r.options + 1] = "-" .. a:sub(j, j + n)
					j = j + 1 + n
				elseif M.VALUE[c] then
					local rest = a:sub(j + 1)
					local value, err = take_value("-" .. c, rest)
					if not value then
						return nil, err or ("-" .. c .. " must end its group of letters or be written -" .. c .. "=VALUE")
					end
					if c == "o" then r.output = value else r.options[#r.options + 1] = "-" .. c .. "=" .. value end
					j = #a + 1
				elseif M.FLAG[c] then
					if c == "z" then operation("compress")
					elseif c == "d" then operation("decompress")
					elseif OTHER_OPERATION[c] then operation(OTHER_OPERATION[c])
					elseif c == "V" then operation("version")
					elseif c == "h" or c == "H" then r.help = true
					elseif c == "c" then r.stdout = true
					elseif c == "f" then r.force = true
					elseif c == "k" then r.remove = false
					elseif c == "r" then r.recursive = true
					else
						if c == "v" then r.verbosity = r.verbosity + 1 end
						if c == "q" then r.verbosity = r.verbosity - 1 end
						r.options[#r.options + 1] = "-" .. c
					end
					j = j + 1
				else
					return nil, "unknown option -" .. c .. (#a > 2 and (" in " .. a) or "")
				end
			end
		end
		i = i + 1
	end
	for k, a in ipairs(args) do
		if not dropped[k] then r.zstd_args[#r.zstd_args + 1] = a end
	end
	return r
end

-- zstd's suffixes for compressed files, and the ones that hold a tar archive.
M.SUFFIXES = { ".zst", ".tzst", ".zstd" }
M.ARCHIVE_SUFFIXES = { ".tar.zst", ".tar.zstd", ".tzst" }

local function ends_with_any(path, suffixes)
	for _, suffix in ipairs(suffixes) do
		if #path > #suffix and path:sub(-#suffix) == suffix then return suffix end
	end
end
function M.compressed_name(path) return ends_with_any(path, M.SUFFIXES) ~= nil end
function M.archive_suffix(path) return ends_with_any(path, M.ARCHIVE_SUFFIXES) end

return M
