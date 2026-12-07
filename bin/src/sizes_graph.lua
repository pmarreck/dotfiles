-- Size formatting and terminal bar charts for sizes. Every function here is pure: the output depends only on the
-- arguments (items, width, scale and style), so the chart can be tested without a terminal.
local bit = require("bit")

local M = {}

local UNITS = { "K", "M", "G", "T", "P", "E" }

-- GNU du -h's format, plus a B on plain byte counts: a value under 10 of its unit rounds up to one decimal, a
-- larger one rounds up to a whole number, and 1024 of a unit becomes 1.0 of the next. The divisors are powers of
-- two, so the divisions are exact in floating point.
function M.human(n)
	if n < 1024 then return string.format("%dB", n) end
	local k = 1
	while k < #UNITS and n >= 1024 ^ (k + 1) do k = k + 1 end
	local d = 1024 ^ k
	local tenths = math.ceil(n * 10 / d)
	if tenths < 100 then return string.format("%d.%d%s", math.floor(tenths / 10), tenths % 10, UNITS[k]) end
	local whole = math.ceil(n / d)
	if whole >= 1024 and k < #UNITS then return "1.0" .. UNITS[k + 1] end
	return string.format("%d%s", whole, UNITS[k])
end

function M.bytes(n) return string.format("%.0f", n) end

-- An axis label: the exact value in the largest unit that shows it with at most one decimal.
function M.tick_label(v)
	if v == 0 then return "0" end
	for k = #UNITS, 1, -1 do
		local q = v / 1024 ^ k
		if q >= 1 and q * 10 == math.floor(q * 10) then
			return string.format(q == math.floor(q) and "%d%s" or "%.1f%s", q, UNITS[k])
		end
	end
	return string.format("%dB", v)
end

-- Display width. East Asian wide characters and common emoji take two cells, combining marks none, and a byte
-- that is not valid UTF-8 one (terminals show a replacement character).
local WIDE = { { 0x1100, 0x115F }, { 0x2E80, 0x303E }, { 0x3041, 0x33FF }, { 0x3400, 0x4DBF }, { 0x4E00, 0x9FFF },
	{ 0xA000, 0xA4CF }, { 0xAC00, 0xD7A3 }, { 0xF900, 0xFAFF }, { 0xFE30, 0xFE4F }, { 0xFF00, 0xFF60 },
	{ 0xFFE0, 0xFFE6 }, { 0x1F300, 0x1F64F }, { 0x1F900, 0x1F9FF }, { 0x20000, 0x3FFFD } }
local function codepoint_width(cp)
	if (cp >= 0x300 and cp <= 0x36F) or (cp >= 0x200B and cp <= 0x200D) or (cp >= 0xFE00 and cp <= 0xFE0F) then
		return 0
	end
	for _, range in ipairs(WIDE) do
		if cp >= range[1] and cp <= range[2] then return 2 end
	end
	return 1
end

-- The characters of s as { text, width } pairs.
local function characters(s)
	local out, i = {}, 1
	while i <= #s do
		local b = s:byte(i)
		local len = (b >= 0xC2 and b < 0xE0 and 2) or (b >= 0xE0 and b < 0xF0 and 3) or (b >= 0xF0 and b < 0xF5 and 4) or 1
		local cp = b
		if len > 1 then
			cp = bit.band(b, ({ 0x1F, 0x0F, 0x07 })[len - 1])
			for j = i + 1, i + len - 1 do
				local c = s:byte(j)
				if not c or c < 0x80 or c > 0xBF then len, cp = 1, b; break end
				cp = cp * 64 + (c - 0x80)
			end
		end
		out[#out + 1] = { s:sub(i, i + len - 1), (len == 1 and b >= 0x80) and 1 or codepoint_width(cp) }
		i = i + len
	end
	return out
end

function M.width(s)
	local total = 0
	for _, c in ipairs(characters(s)) do total = total + c[2] end
	return total
end

-- s in exactly w cells: padded, or cut from the left behind an ellipsis so the end of a path stays visible.
function M.fit(s, w, ellipsis)
	local have = M.width(s)
	if have <= w then return s .. string.rep(" ", w - have) end
	local chars, kept, used = characters(s), {}, M.width(ellipsis)
	for i = #chars, 1, -1 do
		if used + chars[i][2] > w then break end
		table.insert(kept, 1, chars[i][1])
		used = used + chars[i][2]
	end
	return ellipsis .. table.concat(kept) .. string.rep(" ", w - used)
end

local function group(n)
	local s = string.format("%.0f", n)
	return (s:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", ""))
end

-- One status line for stderr while sizes measures path number index of total.
function M.progress_line(index, total, name, entries, width)
	local prefix = string.format("scanning %d/%d ", index, total)
	local suffix = " " .. group(entries) .. " entries"
	local room = math.max(4, width - M.width(prefix) - M.width(suffix) - 1)
	local shown = M.width(name) > room and M.fit(name, room, "…") or name
	return prefix .. shown .. suffix
end

-- Axes map a size to a fraction of the bar area and list their ticks. Each tick label needs its own width plus a
-- gap; the finest spacing whose labels fit (and at most 12 intervals) wins.
local function fits(ticks, bar_w)
	local widest = 0
	for _, v in ipairs(ticks) do widest = math.max(widest, #M.tick_label(v)) end
	return #ticks - 1 <= 12 and (#ticks - 1) * (widest + 1) <= bar_w
end

local function linear_axis(max, bar_w)
	if max > 0 then
		for k = 0, #UNITS do
			for _, m in ipairs({ 1, 2, 5, 10, 20, 50, 100, 200, 500 }) do
				local step = m * 1024 ^ k
				local ticks, intervals = {}, math.ceil(max / step)
				for j = 0, intervals <= 12 and intervals or -1 do ticks[#ticks + 1] = j * step end
				if #ticks > 0 and fits(ticks, bar_w) then
					local hi = ticks[#ticks]
					return { ticks = ticks, position = function(v) return v / hi end }
				end
			end
		end
	end
	local hi = math.max(max, 1)
	return { ticks = { 0, hi }, position = function(v) return v / hi end }
end

-- Logarithmic: ticks every 2, 4, 32 or 1024 times (each lands on 1K, 1M, 1G), from the tick at or below the
-- smallest nonzero size to the one at or above the largest.
local function log_axis(smallest, max, bar_w)
	local ticks, lo_bits, span
	for _, bits in ipairs({ 1, 2, 5, 10 }) do
		lo_bits = 0
		while smallest and 2 ^ (lo_bits + bits) <= smallest do lo_bits = lo_bits + bits end
		local hi_bits = lo_bits + bits
		while 2 ^ hi_bits < max do hi_bits = hi_bits + bits end
		ticks, span = {}, hi_bits - lo_bits
		for j = lo_bits, hi_bits, bits do ticks[#ticks + 1] = 2 ^ j end
		if fits(ticks, bar_w) then break end
	end
	local lo = 2 ^ lo_bits
	return { ticks = ticks, position = function(v)
		if v <= lo then return 0 end
		return math.log(v / lo) / math.log(2) / span
	end }
end

local LEFT = { "▏", "▎", "▍", "▌", "▋", "▊", "▉", "█" }
local COLOR = { both = 75, apparent = 114, disk = 215, axis = 244 }
local SHADE = { apparent = "░", disk = "▒" }
local ASCII = { both = "#", apparent = ".", disk = "+" }

-- Styles: "color" (Unicode blocks in 256 colors, eighth-cell resolution), "unicode" (blocks without color, for
-- NO_COLOR) and "ascii". A cell holds c eighths of the shared part and t eighths of the whole bar.
local function cell(style, c, t, kind)
	if t == 0 then return " " end
	if style == "ascii" then
		if t < 4 then return " " end
		return (c >= t - c) and ASCII.both or ASCII[kind]
	elseif style == "unicode" then
		if c > 0 then return LEFT[c] end
		return t >= 4 and SHADE[kind] or " "
	end
	if c == 8 then return LEFT[8], COLOR.both end
	if c == 0 then return LEFT[t], COLOR[kind] end
	if t == 8 then return LEFT[c], COLOR.both, COLOR[kind] end
	if t == c then return LEFT[c], COLOR.both end
	return LEFT[t], (c >= t - c) and COLOR.both or COLOR[kind]
end

local function painter()
	local parts, fg, bg = {}, nil, nil
	local p = {}
	function p.put(text, want_fg, want_bg)
		if want_fg ~= fg or want_bg ~= bg then
			if fg or bg then parts[#parts + 1] = "\27[0m" end
			if want_fg then parts[#parts + 1] = "\27[38;5;" .. want_fg .. "m" end
			if want_bg then parts[#parts + 1] = "\27[48;5;" .. want_bg .. "m" end
			fg, bg = want_fg, want_bg
		end
		parts[#parts + 1] = text
	end
	function p.done()
		if fg or bg then parts[#parts + 1] = "\27[0m" end
		return table.concat(parts)
	end
	return p
end

local function bar(style, common_e, total_e, kind, bar_w)
	local p = painter()
	for i = 0, bar_w - 1 do
		local c = math.min(8, math.max(0, common_e - 8 * i))
		local t = math.min(8, math.max(0, total_e - 8 * i))
		p.put(cell(style, c, t, kind))
	end
	return p.done()
end

-- The tick's column within the bar area, where -1 is the axis corner below the border.
local function tick_column(fraction, bar_w) return math.floor(fraction * bar_w + 0.5) - 1 end

-- items: { { name = text, apparent = bytes, disk = bytes }, ... }
-- opts: { width = columns, scale = "linear" | "log", style = "color" | "unicode" | "ascii", format = function }
-- Returns the chart as lines ending in newlines: a header, one bar per item, the axis, its labels and a legend.
function M.render(items, opts)
	local ascii = opts.style == "ascii"
	local format = opts.format or M.human
	local arrow, ellipsis = ascii and " -> " or " → ", ascii and "..." or "…"
	local p_axis = ascii and { border = "|", corner = "+", line = "-", tick = "+" }
		or { border = "│", corner = "└", line = "─", tick = "┬" }
	local axis_color = opts.style == "color" and COLOR.axis or nil
	local name_max, aw, dw, max, smallest = 0, 0, 0, 0, nil
	for _, item in ipairs(items) do
		name_max = math.max(name_max, M.width(item.name))
		aw, dw = math.max(aw, #format(item.apparent)), math.max(dw, #format(item.disk))
		local size = math.max(item.apparent, item.disk)
		max = math.max(max, size)
		local low = math.min(item.apparent, item.disk) > 0 and math.min(item.apparent, item.disk) or size
		if low > 0 and (not smallest or low < smallest) then smallest = low end
	end
	local value_w = aw + M.width(arrow) + math.max(dw, #"disk")
	local name_w = math.min(name_max, math.max(8, math.floor(opts.width * 0.4)))
	local bar_w = opts.width - name_w - value_w - 3
	if bar_w < 10 then
		name_w = math.max(math.min(8, name_max), name_w - (10 - bar_w))
		bar_w = math.max(10, opts.width - name_w - value_w - 3)
	end
	local axis = opts.scale == "log" and log_axis(smallest, max, bar_w) or linear_axis(max, bar_w)
	-- The header names the scale over the bars and lines its arrow up with the values' arrows.
	local value_header = "apparent" .. arrow .. "disk"
	local header_start = name_w + 3 + bar_w + aw - #"apparent"
	local room = header_start - 1 - (name_w + 2)
	local scale_label = ""
	for _, label in ipairs(opts.scale == "log" and { "log scale", "log" } or { "linear scale", "linear" }) do
		if scale_label == "" and #label <= room then scale_label = label end
	end
	local lines = { string.rep(" ", name_w + 2) .. scale_label ..
		string.rep(" ", header_start - name_w - 2 - M.width(scale_label)) .. value_header }
	local kinds = {}
	for _, item in ipairs(items) do
		local common, total = math.min(item.apparent, item.disk), math.max(item.apparent, item.disk)
		local kind = (item.apparent > item.disk and "apparent") or (item.disk > item.apparent and "disk") or nil
		local common_e = math.floor(axis.position(common) * bar_w * 8 + 0.5)
		local total_e = math.floor(axis.position(total) * bar_w * 8 + 0.5)
		if common_e > 0 then kinds.both = true end
		if kind and total_e > common_e then kinds[kind] = true end
		local name = item.name:gsub("%c", "?")
		local a = format(item.apparent)
		local p = painter()
		p.put(p_axis.border, axis_color)
		lines[#lines + 1] = M.fit(name, name_w, ellipsis) .. " " .. p.done() ..
			bar(opts.style, common_e, total_e, kind, bar_w) .. " " .. string.rep(" ", aw - #a) .. a .. arrow ..
			format(item.disk)
	end
	local marks = {}
	for _, v in ipairs(axis.ticks) do marks[tick_column(axis.position(v), bar_w)] = true end
	local p = painter()
	p.put(p_axis.corner, axis_color)
	for i = 0, bar_w - 1 do p.put(marks[i] and p_axis.tick or p_axis.line, axis_color) end
	lines[#lines + 1] = string.rep(" ", name_w + 1) .. p.done()
	local row, free = {}, 0
	for _, v in ipairs(axis.ticks) do
		local label = M.tick_label(v)
		local start = math.max(0, tick_column(axis.position(v), bar_w) + 1 - math.floor(#label / 2))
		if start >= free then
			row[#row + 1] = string.rep(" ", start - free) .. label
			free = start + #label + 1
			row[#row + 1] = " "
		end
	end
	lines[#lines + 1] = (string.rep(" ", name_w + 1) .. table.concat(row)):gsub("%s+$", "")
	local legend = {}
	for _, kind in ipairs({ "both", "apparent", "disk" }) do
		if kinds[kind] then
			local text = ({ both = "apparent and on disk", apparent = "apparent only (sparse or compressed)",
				disk = "on disk only (allocation overhead)" })[kind]
			local swatch = painter()
			if opts.style == "color" then swatch.put("█", COLOR[kind])
			else swatch.put(ascii and ASCII[kind] or (kind == "both" and "█" or SHADE[kind])) end
			legend[#legend + 1] = swatch.done() .. " " .. text
		end
	end
	-- The legend wraps at the chart's width, starting under the bars unless an entry would not fit there.
	local widest = 0
	for _, entry in ipairs(legend) do widest = math.max(widest, M.width((entry:gsub("\27%[[%d;]*m", "")))) end
	local indent, line, used = string.rep(" ", math.max(0, math.min(name_w + 2, opts.width - widest))), nil, 0
	for _, entry in ipairs(legend) do
		local w = M.width((entry:gsub("\27%[[%d;]*m", "")))
		if line and used + 3 + w > opts.width then lines[#lines + 1] = line; line = nil end
		if line then line, used = line .. "   " .. entry, used + 3 + w
		else line, used = indent .. entry, #indent + w end
	end
	if line then lines[#lines + 1] = line end
	return table.concat(lines, "\n") .. "\n"
end

return M
