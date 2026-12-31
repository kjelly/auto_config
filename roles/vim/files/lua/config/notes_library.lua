-- Markdown library operations shared by keyboard and controller entry points.
local api, fn, uv = vim.api, vim.fn, vim.uv
local M = {}

function M.project_dir(root, previous)
	local path = api.nvim_buf_get_name(0)
	if vim.bo.filetype == "notes-home" or vim.fs.relpath(root, path) then
		if previous then
			return previous
		end
	elseif path ~= "" and vim.bo.buftype == "" then
		local git = vim.fs.root(vim.fs.dirname(path), ".git")
		if git then
			return git
		end
	end
	local cwd = fn.getcwd()
	return vim.fs.root(cwd, ".git") or cwd
end

function M.project(root, dir)
	local legacy = vim.fs.joinpath(root, dir:gsub("^/", ""):gsub("/", "-") .. ".md")
	if uv.fs_lstat(legacy) or fn.bufexists(legacy) == 1 then
		return legacy
	end
	local name = vim.fs.basename(dir):gsub("[^%w_.%-\128-\255]", "-"):gsub("^%.+", "")
	return vim.fs.joinpath(root, "projects", name .. "-" .. fn.sha256(dir):sub(1, 8) .. ".md")
end

function M.today(root)
	return vim.fs.joinpath(root, "journals", os.date("%Y-%m-%d.md"))
end

-- Check each parent before creating a directory, including on a first write.
local function prepare(root, path)
	local rel = vim.fs.relpath(root, path)
	assert(rel and not rel:match("^%.") and not rel:find("/%.") and not rel:find("%c"), "無效的筆記路徑")
	local dir = root
	for part in rel:gmatch("([^/]+)/") do
		dir = vim.fs.joinpath(dir, part)
		if not uv.fs_lstat(dir) then
			assert(uv.fs_mkdir(dir, 448))
		end
		assert(uv.fs_realpath(dir) == dir and fn.isdirectory(dir) == 1, "無效的筆記目錄")
	end
	if uv.fs_lstat(path) then
		assert(uv.fs_realpath(path) == path and fn.filereadable(path) == 1, "無效的筆記檔案")
	end
end

function M.prepare(root, path, adding)
	prepare(root, path)
	if path == M.today(root) and not uv.fs_lstat(path) then
		local template = vim.fs.joinpath(root, "templates", "daily template.md")
		if uv.fs_realpath(template) == template and fn.filereadable(template) == 1 then
			if adding then
				return fn.readfile(template)
			end
			-- Preserve EditTodayNote's first-open template without overwriting a race.
			assert(uv.fs_copyfile(template, path, { excl = true }))
		end
	end
end

-- Keep the index in memory. Never copy note contents to a persistent cache.
local cache = {}
local function header(path, buf)
	if buf and api.nvim_buf_is_loaded(buf) and api.nvim_buf_get_name(buf) == path then
		return api.nvim_buf_get_lines(buf, 0, 100, false)
	end
	local fd = uv.fs_open(path, "r", 0)
	if not fd then
		return {}
	end
	local text = uv.fs_read(fd, 16384, 0) or ""
	uv.fs_close(fd)
	return vim.split(text, "\n", { plain = true })
end

local function parse(path, lines)
	local heading, first, second, fence, yaml
	for i, line in ipairs(lines) do
		line = vim.trim(line:gsub("^\239\187\191", ""):gsub("%c", " "))
		local mark = line:match("^(```+)") or line:match("^(~~~+)")
		if i == 1 and line == "---" then
			yaml = true
		elseif yaml then
			yaml = line ~= "---" and line ~= "..."
		elseif fence then
			if mark and mark:sub(1, #fence) == fence then
				fence = nil
			end
		elseif mark then
			fence = mark
		elseif line ~= "" then
			local hashes, title = line:match("^(#+)%s+(.+)")
			if hashes and #hashes <= 6 then
				heading = heading or title:gsub("%s+#+$", "")
			elseif not first then
				first = line
			elseif not second then
				second = line
			end
			if heading and first then
				break
			end
		end
	end
	local title = heading or first or vim.fs.basename(path)
	local summary = heading and first or second or ""
	return { title = fn.strcharpart(title, 0, 52), summary = fn.strcharpart(summary, 0, 64) }
end

function M.describe(path, buf)
	local stat = uv.fs_stat(path)
	local stamp = stat and table.concat({ stat.size, stat.mtime.sec, stat.mtime.nsec }, ":")
	if buf and api.nvim_buf_is_loaded(buf) and api.nvim_buf_get_name(buf) == path then
		stamp = "buf:" .. buf .. ":" .. api.nvim_buf_get_changedtick(buf)
	end
	if not cache[path] or not stamp or cache[path].stamp ~= stamp then
		cache[path] = parse(path, header(path, buf))
		cache[path].stamp = stamp
	end
	return cache[path]
end

function M.item(root, path, buf)
	local d = M.describe(path, buf)
	local rel = vim.fs.relpath(root, path)
	local label = d.title .. "  ·  " .. rel
	if d.summary ~= "" then
		label = label .. "  —  " .. d.summary
	end
	return { path = path, rel = rel, title = d.title, label = label:gsub("%c", " "), buf = buf }
end

function M.preview(item)
	if
		item
		and (
			uv.fs_realpath(item.path) == item.path
			or (item.buf and api.nvim_buf_is_loaded(item.buf) and api.nvim_buf_get_name(item.buf) == item.path)
		)
	then
		return table.concat(header(item.path, item.buf), "\n")
	end
	return ""
end

function M.all(root)
	local items, buffers = {}, {}
	for _, b in ipairs(api.nvim_list_bufs()) do
		if api.nvim_buf_is_loaded(b) then
			buffers[api.nvim_buf_get_name(b)] = b
		end
	end
	for rel, kind in
		vim.fs.dir(root, {
			depth = math.huge,
			skip = function(dir)
				return not vim.fs.basename(dir):match("^%.")
			end,
		})
	do
		if kind == "file" and rel:lower():match("%.md$") and not vim.fs.basename(rel):match("^%.") then
			local path = vim.fs.joinpath(root, rel)
			table.insert(items, M.item(root, path, buffers[path]))
		end
	end
	return items
end

function M.suggest(path)
	local name = M.describe(path).title:gsub("%.[mM][dD]$", ""):gsub('[/\\:*?"<>|%[%]]', "-"):gsub("^%.+", "")
	return (name == "" and "筆記" or name) .. ".md"
end

function M.move(root, buf, name)
	local src = api.nvim_buf_get_name(buf)
	assert(
		vim.fs.relpath(root, src)
			and src:lower():match("%.md$")
			and uv.fs_realpath(src) == src
			and fn.filereadable(src) == 1,
		"請先儲存筆記"
	)
	assert(
		name ~= "" and not name:match("^[/%.]") and not name:find("/%.") and not name:find("[\\%c%[%]]"),
		"請輸入庫內相對路徑，不含方括號"
	)
	local path = vim.fs.joinpath(root, name:lower():match("%.md$") and name or name .. ".md")
	prepare(root, path)
	assert(not uv.fs_lstat(path) and fn.bufexists(path) == 0, "目標檔案或 Buffer 已存在")
	-- A link fails atomically if another process creates the destination.
	assert(uv.fs_link(src, path))
	local ok, err = pcall(api.nvim_buf_set_name, buf, path)
	if not ok then
		uv.fs_unlink(path)
		error(err)
	end
	local removed, reason = uv.fs_unlink(src)
	if not removed then
		api.nvim_buf_set_name(buf, src)
		uv.fs_unlink(path)
		error(reason)
	end
	-- Renaming a buffer makes every later :write fail with E13. An intercepted
	-- write! clears that flag without touching the disk or the modified state.
	api.nvim_create_autocmd("BufWriteCmd", { buffer = buf, once = true, callback = function() end })
	api.nvim_buf_call(buf, function()
		vim.cmd("silent write!")
	end)
	return path
end

return M
