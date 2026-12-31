-- Build a snapshot on demand. Loaded text wins over disk, including new drafts.
local api, fn = vim.api, vim.fn
local library = require("config.notes_library")
local M = {}

local function stem(name)
	return (name:gsub("%.[mM][dD]$", ""))
end

local function catalog(root)
	local files = {}
	for _, item in ipairs(library.all(root)) do
		files[item.path] = item
	end
	for _, buf in ipairs(api.nvim_list_bufs()) do
		local path = api.nvim_buf_get_name(buf)
		local rel = vim.fs.relpath(root, path)
		if
			rel
			and not files[path]
			and stem(rel) ~= rel
			and not rel:match("^%.")
			and not rel:find("/%.")
			and api.nvim_buf_is_loaded(buf)
			and vim.bo[buf].buftype == ""
			and not vim.uv.fs_lstat(path)
			and vim.uv.fs_realpath(vim.fs.dirname(path)) == vim.fs.dirname(path)
		then
			files[path] = library.item(root, path, buf)
		end
	end
	local list, paths = {}, vim.tbl_keys(files)
	table.sort(paths)
	for _, path in ipairs(paths) do
		local item = files[path]
		if not item.rel:match("^templates/") then
			item.name = stem(item.rel)
			table.insert(list, item)
		end
	end
	return list
end

-- Explicitly qualify root files when a short name would be ambiguous.
function M.names(root)
	local index = { files = catalog(root), paths = {}, aliases = {}, tags = {}, tasks = {} }
	for _, item in ipairs(index.files) do
		index.paths[item.name] = item
		for _, alias in ipairs({ vim.fs.basename(item.name), item.title }) do
			if index.aliases[alias] == nil then
				index.aliases[alias] = item
			elseif index.aliases[alias] ~= item then
				index.aliases[alias] = false
			end
		end
	end
	for _, item in ipairs(index.files) do
		item.link = not item.name:find("/", 1, true) and index.aliases[item.name] == false and "./" .. item.name
			or item.name
	end
	return index
end

function M.resolve(index, name)
	name = stem(vim.trim(name))
	if name:find("/", 1, true) then
		local item = index.paths[(name:gsub("^%./", ""))]
		if item then
			return item
		end
	end
	return index.aliases[name]
end

function M.complete(root)
	local col = fn.col(".")
	local suffix = fn.getline("."):sub(col):match("^%]%]") and "" or "]]"
	local matches = {}
	for _, item in ipairs(M.names(root).files) do
		table.insert(matches, { word = item.link .. suffix, abbr = item.title, menu = item.rel })
	end
	if #matches > 0 then
		fn.complete(col, matches)
	end
end

-- Mask code with spaces so byte offsets still address the original UTF-8 text.
-- Indented lines are code only outside a list, so nested items stay visible.
local function prose(lines, visit)
	local fence, list
	for row, line in ipairs(lines) do
		local mark = line:match("^%s*(```+)[^`]*$") or line:match("^%s*(~~~+)")
		if fence then
			if mark and mark:sub(1, #fence) == fence and vim.trim(line) == mark then
				fence = nil
			end
		elseif mark then
			fence = mark
		else
			local indented = line:match("^    ") or line:match("^\t")
			if not indented and line:match("%S") then
				list = line:match("^%s*[-+*]%s") or line:match("^%s*%d+[.)]%s") or (list and line:match("^%s"))
			end
			if list or not indented then
				local text = line:gsub("((`+).-%2)", function(code)
					return string.rep(" ", #code)
				end)
				visit(row, line, text)
			end
		end
	end
end

local function checkbox(text)
	local col, mark = text:match("^%s*[-+*]%s+%[()([ xX])%]%s+")
	if col then
		return col, mark
	end
	return text:match("^%s*%d+[.)]%s+%[()([ xX])%]%s+")
end

function M.toggle()
	local target = fn.line(".")
	local col, mark
	prose(api.nvim_buf_get_lines(0, 0, target, false), function(row, _, text)
		if row == target then
			col, mark = checkbox(text)
		end
	end)
	if not col then
		return vim.notify("這一行沒有待辦")
	end
	api.nvim_buf_set_text(0, target - 1, col - 1, target - 1, col, { mark == " " and "x" or " " })
end

local function scan(index, item, lines)
	item.tags, item.links = {}, {}
	prose(lines, function(row, line, text)
		for first, name, after in text:gmatch("()%[%[([^%[%]]+)%]%]()") do
			table.insert(item.links, { line = row, col = first - 1, stop = after - 1, text = line, name = name })
		end
		local body = text:gsub("%[%[[^%[%]]+%]%]", " ")
		for _, match in ipairs(fn.matchstrlist({ body }, [[\%(^\|\s\)#\zs[[:keyword:]/-]\+]])) do
			local tag = match.text
			item.tags[tag], index.tags[tag] = true, true
		end
		local col, mark = checkbox(text)
		if col then
			local project = item.name:match("^projects/([^/]+)") or item.name:match("^([^/]+)/") or "根目錄"
			table.insert(index.tasks, {
				item = item,
				project = project,
				line = row,
				col = col - 1,
				done = mark ~= " ",
				text = line,
			})
		end
	end)
end

function M.read(root)
	local index = M.names(root)
	for _, item in ipairs(index.files) do
		local lines = item.buf and api.nvim_buf_get_lines(item.buf, 0, -1, false) or fn.readfile(item.path)
		scan(index, item, lines)
	end
	return index
end

-- One result per source line, retaining every occurrence for a confirmed move.
function M.references(index, path)
	local rows = {}
	for _, item in ipairs(index.files) do
		local row
		for _, link in ipairs(item.links) do
			local target = M.resolve(index, link.name)
			if target and target.path == path then
				if not row or row.line ~= link.line then
					row = { item = item, line = link.line, text = link.text, cols = {} }
					table.insert(rows, row)
				end
				table.insert(row.cols, link)
			end
		end
	end
	return rows
end

-- Check every previewed line before moving anything. Never write through a
-- buffer that already had edits when the user confirmed the move.
function M.move(root, buf, name, rows)
	local changes = {}
	for _, row in ipairs(rows) do
		local b = row.item.buf or fn.bufadd(row.item.path)
		fn.bufload(b)
		assert(
			api.nvim_buf_get_name(b) == row.item.path
				and vim.bo[b].modifiable
				and api.nvim_buf_get_lines(b, row.line - 1, row.line, false)[1] == row.text,
			"引用已變動，請重新預覽"
		)
		changes[b] = changes[b] or {}
		table.insert(changes[b], row)
	end
	local path = library.move(root, buf, name)
	local link = stem(vim.fs.relpath(root, path))
	if not link:find("/", 1, true) then
		link = "./" .. link
	end
	for b, edits in pairs(changes) do
		local dirty = vim.bo[b].modified
		vim.bo[b].buflisted = true
		for _, row in ipairs(edits) do
			local line = row.line - 1
			for i = #row.cols, 1, -1 do
				local ref = row.cols[i]
				api.nvim_buf_set_text(b, line, ref.col + 2, line, ref.stop - 2, { link })
			end
		end
		if not dirty then
			local ok, err = pcall(api.nvim_buf_call, b, function()
				vim.cmd("silent write")
			end)
			if not ok then
				vim.notify("引用更新仍在 Buffer：" .. tostring(err), vim.log.levels.WARN)
			end
		end
	end
	return path
end

return M
