-- Keep editing and navigation independent of Markdown metadata or a database.
local M = {}
local api, fn, uv = vim.api, vim.fn, vim.uv
local limit = 4 * 1024 * 1024
local function loaded(path)
	for _, b in ipairs(api.nvim_list_bufs()) do
		if api.nvim_buf_is_loaded(b) and api.nvim_buf_get_name(b) == path then
			return b
		end
	end
end

function M.scan(dir)
	local rows = {}
	for name, kind in vim.fs.dir(dir) do
		if not name:find("^%.") and not name:find("%c") then
			local folder = kind == "directory"
			if folder or (kind == "file" and name:lower():match("%.md$")) then
				table.insert(rows, { path = vim.fs.joinpath(dir, name), label = name, folder = folder })
			end
		end
	end
	table.sort(rows, function(a, b)
		if a.folder ~= b.folder then
			return a.folder
		end
		return a.label < b.label
	end)
	return rows
end

function M.read(path)
	local stat = uv.fs_lstat(path)
	assert(stat and stat.type == "file", "檔案已移動")
	assert(stat.size <= limit, "超過 4 MiB，請直接開檔")
	local fd = assert(uv.fs_open(path, "r", 0))
	local bytes = uv.fs_read(fd, stat.size, 0)
	uv.fs_close(fd)
	assert(bytes and #bytes == stat.size and not bytes:find("\0", 1, true), "無法讀取純文字")
	local eol = bytes:find("\r\n", 1, true) and "\r\n" or "\n"
	local b = loaded(path)
	local lines = vim.split(bytes:gsub("\r\n", "\n"):gsub("\n$", ""), "\n", { plain = true })
	local doc = { path = path, bytes = bytes, lines = lines, eol = eol }
	if b then
		local current = api.nvim_buf_get_lines(b, 0, -1, false)
		doc.busy = vim.bo[b].modified or not vim.deep_equal(current, lines)
		doc.lines = current
	end
	return doc
end

local function write(path, bytes, flags, mode)
	local fd, err = uv.fs_open(path, flags, mode)
	assert(fd, err)
	local n, msg = uv.fs_write(fd, bytes, 0)
	local ok = n == #bytes and uv.fs_fsync(fd)
	uv.fs_close(fd)
	if not ok then
		uv.fs_unlink(path)
		error(msg or "寫入失敗")
	end
end

function M.create(root, lines, dir)
	dir = dir or vim.fs.joinpath(root, "inbox")
	assert(dir == root or dir:sub(1, #root + 1) == root .. "/", "目錄不在筆記庫")
	fn.mkdir(dir, "p", 448)
	assert(uv.fs_realpath(dir) == dir, "目錄不可為連結")
	local body = table.concat(lines, "\n") .. "\n"
	assert(body:find("%S"), "請先輸入內容")
	assert(#body <= limit, "超過 4 MiB")
	local prefix = os.date("%Y%m%d-%H%M%S")
	for i = 0, 999 do
		local path = vim.fs.joinpath(dir, prefix .. (i == 0 and "" or "-" .. i) .. ".md")
		if not uv.fs_lstat(path) and not loaded(path) then
			write(path, body, "wx", 384)
			return path
		end
	end
	error("檔名重複，請重試")
end

function M.save(doc, lines)
	local path = doc.path
	local b = loaded(path)
	local stat = uv.fs_lstat(path)
	assert(
		stat and stat.nlink == 1 and fn.filewritable(path) == 1 and uv.fs_realpath(path) == path,
		"無法安全寫入此檔案"
	)
	assert(
		not doc.busy and not (b and (vim.bo[b].modified or vim.bo[b].readonly)),
		"有未存變更或唯讀，請另存草稿"
	)
	assert(
		doc.eol ~= "\r\n" or not doc.bytes:gsub("\r\n", ""):find("\n", 1, true),
		"混合換行格式，請使用原生編輯"
	)
	local body = table.concat(lines, doc.eol) .. (doc.bytes:sub(-1) == "\n" and doc.eol or "")
	assert(#body <= limit, "超過 4 MiB")
	local tmp = path .. ".notes-" .. uv.hrtime()
	write(tmp, body, "wx", bit.band(stat.mode, 511))
	local ok, err = pcall(function()
		assert(M.read(path).bytes == doc.bytes, "原檔已變更，請另存草稿")
		assert(uv.fs_rename(tmp, path))
	end)
	if not ok then
		uv.fs_unlink(tmp)
		error(err)
	end
	if b then
		pcall(api.nvim_buf_call, b, function()
			vim.cmd("silent checktime")
		end)
	end
end

-- Yield between small batches. Leaving the results page cancels further reads.
function M.search(root, query, active, finish)
	local queue, rows, skipped = { root }, {}, 0
	local needle = fn.tolower(query)
	local function batch()
		if not active() then
			return
		end
		for _ = 1, 12 do
			local path = table.remove(queue)
			if not path or #rows >= 300 then
				table.sort(rows, function(a, b)
					return a.path == b.path and a.line < b.line or a.path < b.path
				end)
				return finish(rows, skipped)
			end
			local stat = uv.fs_lstat(path)
			if stat and stat.type == "directory" then
				local ok, items = pcall(M.scan, path)
				if ok then
					for _, item in ipairs(items) do
						table.insert(queue, item.path)
					end
				else
					skipped = skipped + 1
				end
			else
				local ok, doc = pcall(M.read, path)
				if not ok then
					skipped = skipped + 1
				else
					local label = path:sub(#root + 2)
					local found = false
					for i, line in ipairs(doc.lines) do
						local at = fn.tolower(line):find(needle, 1, true)
						if at then
							local start = math.max(0, fn.charidx(line, at - 1) - 10)
							table.insert(rows, {
								path = path,
								line = i,
								label = fn.strcharpart(line, start, 60) .. " · " .. label .. ":" .. i,
							})
							found = true
							if #rows >= 300 then
								break
							end
						end
					end
					if not found and fn.tolower(label):find(needle, 1, true) then
						table.insert(rows, { path = path, line = 1, label = label })
					end
				end
			end
		end
		vim.schedule(batch)
	end
	batch()
end

return M
