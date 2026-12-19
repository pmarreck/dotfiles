-- zst_frame: extended attributes carried in a zstd skippable frame at the end of a .tar.zst archive.
--
-- zstd decoders skip skippable frames, so tar, zstd and libarchive read the archive exactly as if the frame were
-- not there, while zst finds it from the end of the file. Layout, with integers little-endian:
--
--   magic    4 bytes  0x184D2A5A, one of the sixteen skippable frame magic numbers
--   size     4 bytes  the length of everything after this field: the body plus 12
--   body              NDJSON from `xattr-stream --json --nofollow dump -r`, paths relative to the archive's root
--   length   4 bytes  the length of the body
--   tag      8 bytes  "ZSTXATR1", the 1 being the version of this layout
--
-- A frame goes last because GNU tar recognizes a compressed archive by its first bytes, and a skippable frame there
-- hides the zstd magic number from it.
local M = {}

M.MAGIC = 0x184D2A5A
M.TAG = "ZSTXATR1"
local TAG_FAMILY = "ZSTXATR"
local HEADER, FOOTER = 8, 12

local function le32(n)
	return string.char(n % 256, math.floor(n / 256) % 256, math.floor(n / 65536) % 256, math.floor(n / 16777216))
end
local function read_le32(s, i)
	local a, b, c, d = s:byte(i, i + 3)
	return a + b * 256 + c * 65536 + d * 16777216
end

-- The frame holding body.
function M.encode(body)
	assert(#body + FOOTER <= 0xFFFFFFFF, "extended attribute dump too large for a skippable frame")
	return le32(M.MAGIC) .. le32(#body + FOOTER) .. body .. le32(#body) .. M.TAG
end

-- The body of the frame ending the file at path; nil when there is none; nil and a message when the frame is
-- damaged or from a later version of this layout.
function M.find(path)
	local file, err = io.open(path, "rb")
	if not file then return nil, err end
	local size = file:seek("end")
	if size < HEADER + FOOTER then
		file:close()
		return nil
	end
	file:seek("set", size - FOOTER)
	local footer = file:read(FOOTER)
	local tag = footer:sub(5)
	if tag:sub(1, #TAG_FAMILY) ~= TAG_FAMILY then
		file:close()
		return nil
	end
	if tag ~= M.TAG then
		file:close()
		return nil, "its extended attributes are stored in a newer format (" .. tag .. ")"
	end
	local length = read_le32(footer, 1)
	local start = size - FOOTER - length - HEADER
	local header = start >= 0 and file:seek("set", start) and file:read(HEADER)
	if not header or read_le32(header, 1) ~= M.MAGIC or read_le32(header, 5) ~= length + FOOTER then
		file:close()
		return nil, "its extended attribute frame is damaged"
	end
	local body = file:read(length)
	file:close()
	if not body or #body ~= length then return nil, "its extended attribute frame is damaged" end
	return body
end

return M
