-- Exact header tags, independent of file discovery and rendering.
local M = {}

local function trim(s)
	return s:match("^%s*(.-)%s*$")
end

local function scalar(s)
	s = trim(s)
	local quoted = s:match('^"(.*)"$') or s:match("^'(.*)'$")
	return quoted or s
end

local function key(tag)
	return trim(tag):gsub("^#", ""):lower()
end

function M.query(terms)
	local query, seen = {}, {}
	for _, value in ipairs(terms) do
		local tag = key(value)
		if tag == "" then return nil, "expected a nonempty tag after --search" end
		if not seen[tag] then
			query[#query + 1] = tag
			seen[tag] = true
		end
	end
	return query
end

-- A narrow convention for legacy headers, not a general YAML parser.
-- Only top-level tags and direct metadata.tags are eligible. In particular,
-- a line indented under a multiline description is not metadata.
local function legacy(block)
	local header, nested, indent, list = {}, false, nil, nil
	for line in block:gmatch("[^\n]+") do
		local spaces, name, value = line:match("^( *)([%w_%-]+):%s*(.*)$")
		if spaces == "" then
			nested, indent, list = name == "metadata" and value == "", nil, nil
			if name == "description" or name == "name" or name == "subject" then
				header[name] = scalar(value)
			end
		elseif nested and spaces then
			indent = indent or #spaces
		end
		if name == "tags" and (spaces == "" or (nested and #spaces == indent)) then
			if value == "" then
				header.tags, list = {}, #spaces
			else
				header.tags, list = value:match("^%[(.*)%]$") or scalar(value), nil
			end
		elseif list then
			local pad, item = line:match("^( *)%-%s+(.+)$")
			if pad and #pad >= list then
				header.tags[#header.tags + 1] = scalar(item)
			elseif not line:match("^%s*#") then list = nil end
		end
	end
	return header
end

-- O(header bytes + tag bytes + query size) per document.
function M.match(document, query)
	local header = document.frontmatter
	if document.format == "legacy-text" then header = legacy(header) end
	local tags = header.tags
	if not tags and type(header.metadata) == "table" then tags = header.metadata.tags end
	local available = {}
	if type(tags) == "string" then
		for tag in tags:gmatch("[^,]+") do available[key(scalar(tag))] = true end
	elseif type(tags) == "table" then
		for _, tag in ipairs(tags) do
			if type(tag) == "string" then available[key(tag)] = true end
		end
	end
	local matched = {}
	for _, tag in ipairs(query) do
		if available[tag] then matched[#matched + 1] = tag end
	end
	if #matched == 0 then return false end
	document.matched_tags = matched
	for _, field in ipairs({ "subject", "description", "name" }) do
		if type(header[field]) == "string" and header[field] ~= "" then
			document.summary = header[field]
			break
		end
	end
	return true
end

-- O(h log h) comparisons for h hits.
function M.before(a, b)
	if #a.matched_tags == #b.matched_tags then return a.path < b.path end
	return #a.matched_tags > #b.matched_tags
end

function M.line(doc, total)
	return string.format("%d/%d  %s  %s", #doc.matched_tags, total,
		doc.path:gsub("%c", "?"), (doc.summary or ""):gsub("%c", " "))
end

return M
