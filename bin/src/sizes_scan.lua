-- Apparent (logical) and on-disk (physical) sizes of a path tree, through the LuaJIT FFI instead of du.
-- Counts as GNU du -s does: symlinks are not followed, a file with several hard links counts once per measured
-- path, the disk size is st_blocks * 512 for every entry, and the apparent size is st_size for every entry except
-- directories, which count as zero (as du --apparent-size does, whatever size the filesystem reports for them).
local ffi = require("ffi")
local bit = require("bit")

local M = {}

-- Offsets avoid declaring whole libc structs whose layouts differ by platform (see lib/shell_startup/posix_fs.lua).
-- stat: Linux x86_64 {u64 dev, u64 ino, u64 nlink, u32 mode, ..., i64 size @48, i64 blksize, i64 blocks @64};
-- Linux arm64 (asm-generic) {u64 dev, u64 ino, u32 mode, u32 nlink, ..., i64 size @48, i32 blksize, i64 blocks @64};
-- macOS 64-bit-inode stat {i32 dev, u16 mode, u16 nlink, u64 ino, ..., i64 size @96, i64 blocks @104}.
-- dirent d_name: glibc {ino, off, reclen, type, name @19}; macOS {ino, seekoff, reclen, namlen, type, name @21}.
-- macOS x86_64 needs the $INODE64 symbols, so it is left unsupported rather than guessed.
local LAYOUTS = {
	["Linux/x64"] = { dev = { 0, "uint64_t *" }, ino = { 8, "uint64_t *" }, nlink = { 16, "uint64_t *" },
		mode = { 24, "uint32_t *" }, size = 48, blocks = 64, name = 19, xstat_version = 1 },
	["Linux/arm64"] = { dev = { 0, "uint64_t *" }, ino = { 8, "uint64_t *" }, nlink = { 20, "uint32_t *" },
		mode = { 16, "uint32_t *" }, size = 48, blocks = 64, name = 19, xstat_version = 0 },
	["OSX/arm64"] = { dev = { 0, "int32_t *" }, ino = { 8, "uint64_t *" }, nlink = { 6, "uint16_t *" },
		mode = { 4, "uint16_t *" }, size = 96, blocks = 104, name = 21 },
}
local layout = LAYOUTS[ffi.os .. "/" .. ffi.arch]
M.platform = ffi.os .. "/" .. ffi.arch
M.supported = layout ~= nil

ffi.cdef([[
	int lstat(const char *path, void *buf);
	int __lxstat(int version, const char *path, void *buf);
	void *opendir(const char *name);
	void *readdir(void *dirp);
	int closedir(void *dirp);
	char *strerror(int errnum);
]])

-- glibc before 2.33 exports only __lxstat.
local has_lstat, lstat = pcall(function() return ffi.C.lstat end)
if not has_lstat and layout and layout.xstat_version then
	lstat = function(path, buf) return ffi.C.__lxstat(layout.xstat_version, path, buf) end
end

local S_IFMT, S_IFDIR = 0xF000, 0x4000
local buffer = ffi.new("uint8_t[512]")

local function field(spec) return ffi.cast(spec[2], buffer + spec[1])[0] end
local function int64(offset) return tonumber(ffi.cast("int64_t *", buffer + offset)[0]) end
local function errno_text() return ffi.string(ffi.C.strerror(ffi.errno())) end

local function join(dir, name)
	if dir:sub(-1) == "/" then return dir .. name end
	return dir .. "/" .. name
end

-- lstat facts for one path: { directory = bool, mode = st_mode, apparent = bytes, disk = bytes,
-- link_key = string or nil },
-- or nil and an error message. link_key identifies a non-directory with more than one hard link.
function M.entry(path)
	if lstat(path, buffer) ~= 0 then return nil, errno_text() end
	local directory = bit.band(tonumber(field(layout.mode)), S_IFMT) == S_IFDIR
	local info = { directory = directory, mode = tonumber(field(layout.mode)), apparent = directory and 0 or int64(layout.size), disk = int64(layout.blocks) * 512 }
	if not directory and tonumber(field(layout.nlink)) > 1 then
		info.link_key = tostring(field(layout.dev)) .. ":" .. tostring(field(layout.ino))
	end
	return info
end

-- Entry names of a directory, excluding "." and "..", or nil and an error message.
function M.list(path)
	local dir = ffi.C.opendir(path)
	if dir == nil then return nil, errno_text() end
	local names = {}
	while true do
		local entry = ffi.C.readdir(dir)
		if entry == nil then break end
		local name = ffi.string(ffi.cast("const char *", entry) + layout.name)
		if name ~= "." and name ~= ".." then names[#names + 1] = name end
	end
	ffi.C.closedir(dir)
	return names
end

-- Measure a whole tree. on_entry(count) is called after each entry (for progress); on_error(message) for each
-- entry that cannot be read, after which the walk continues. Returns the top entry (nil and a message when the
-- path itself cannot be read) plus apparent and disk totals.
function M.measure(path, on_entry, on_error)
	local top, message = M.entry(path)
	if not top then return nil, message end
	local seen, count = {}, 0
	local apparent, disk = 0, 0
	local stack = { { path, top } }
	while #stack > 0 do
		local item = table.remove(stack)
		local current, info = item[1], item[2]
		if not info.link_key or not seen[info.link_key] then
			if info.link_key then seen[info.link_key] = true end
			apparent, disk = apparent + info.apparent, disk + info.disk
		end
		count = count + 1
		if on_entry then on_entry(count) end
		if info.directory then
			local names, err = M.list(current)
			if not names then
				if on_error then on_error("cannot read directory '" .. current .. "': " .. err) end
			else
				for i = #names, 1, -1 do
					local child = join(current, names[i])
					local child_info, child_err = M.entry(child)
					if child_info then
						stack[#stack + 1] = { child, child_info }
					elseif on_error then
						on_error("cannot access '" .. child .. "': " .. child_err)
					end
				end
			end
		end
	end
	return top, apparent, disk
end

return M
