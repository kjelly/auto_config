-- Opt-in local notes browser. All controller maps live on a disposable preview.
local M = {}
local api = vim.api
local sessions = {}

local function scan(dir)
	local rows = {}
	for name, kind in vim.fs.dir(dir) do
		if name:sub(1, 1) ~= "." and not name:find("%c") then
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

local function snapshot(path)
	local buf = vim.fn.bufnr(path)
	if buf > 0 and api.nvim_buf_is_loaded(buf) and api.nvim_buf_get_name(buf) == path then
		return api.nvim_buf_get_lines(buf, 0, -1, false)
	end
	local stat = vim.uv.fs_lstat(path)
	if not stat or stat.type ~= "file" or vim.fn.filereadable(path) == 0 then
		error("檔案已移動或無法讀取")
	end
	if stat.size > 4 * 1024 * 1024 then
		error("超過 4 MiB，請直接用 Neovim 開檔")
	end
	return vim.fn.readfile(path)
end

function M.open()
	local root = vim.fs.normalize(vim.g.notes_root or "~/notes")
	root = vim.uv.fs_realpath(root)
	if not root or vim.fn.isdirectory(root) ~= 1 then
		vim.notify("找不到筆記目錄，請建立 ~/notes 或設定 g:notes_root", vim.log.levels.WARN)
		return
	end
	local s = sessions[root] or { stack = { { dir = root } }, pins = {}, views = {} }
	sessions[root] = s
	local buf = api.nvim_create_buf(false, true)
	vim.bo[buf].bufhidden = "wipe"
	vim.bo[buf].modeline = false
	vim.bo[buf].undolevels = -1
	vim.bo[buf].filetype = "notes-browser"
	local function geometry()
		local w = math.max(1, math.min(92, vim.o.columns - 4))
		local h = math.max(1, vim.o.lines - 6)
		return { relative = "editor", width = w, height = h, row = 1, col = math.floor((vim.o.columns - w - 2) / 2) }
	end
	local win = api.nvim_open_win(buf, true, vim.tbl_extend("force", geometry(), {
		style = "minimal", border = "single", title = " 筆記 ",
	}))
	local opt = vim.wo[win]
	opt.cursorlineopt = "line"
	opt.spell = false
	opt.linebreak = true
	opt.smoothscroll = true
	opt.breakindent = true
	opt.scrolloff = 0
	local rows, reading = {}, nil
	local function frame()
		return s.pinned and s.starred or s.stack[#s.stack]
	end
	local function remember()
		if reading then
			s.views[reading] = vim.fn.winsaveview()
		else
			local item = rows[api.nvim_win_get_cursor(win)[1]]
			frame().selected = item and item.path
			frame().view = vim.fn.winsaveview()
		end
	end
	local function paint(lines, title, view)
		vim.bo[buf].modifiable = true
		api.nvim_buf_set_lines(buf, 0, -1, false, lines)
		vim.bo[buf].modifiable = false
		opt.wrap = reading ~= nil
		opt.cursorline = not reading
		local hint = reading and " ↔ 翻頁  Enter 編輯  BS 返回 " or " Tab 釘選區  Space 釘選  Enter 開啟 "
		if api.nvim_win_get_width(win) < 36 then
			hint = reading and " Enter 編輯  BS 返回 " or " Tab 切換  Enter 開啟 "
		end
		api.nvim_win_set_config(win, { title = " " .. title .. " ", footer = hint })
		vim.fn.winrestview(view or { lnum = 1, col = 0, topline = 1, skipcol = 0, leftcol = 0 })
	end
	local function listing()
		reading = nil
		local f = frame()
		if s.pinned then
			rows = {}
			for _, path in ipairs(s.pins) do
				table.insert(rows, { label = path:sub(#root + 2), path = path })
			end
		else
			local ok, result = pcall(scan, f.dir)
			rows = ok and result or {}
			if not ok then
				vim.notify(tostring(result), vim.log.levels.WARN)
			end
		end
		local lines, index = {}, 1
		for i, item in ipairs(rows) do
			local mark = item.folder and "▸ " or (vim.list_contains(s.pins, item.path) and "★ " or "  ")
			lines[i] = mark .. item.label
			if f.selected == item.path then
				index = i
			end
		end
		if #lines == 0 then
			lines[1] = s.pinned and "尚無釘選 · Tab 返回" or "這裡沒有 Markdown 筆記"
		end
		local view = f.view or { topline = 1, col = 0, leftcol = 0 }
		view.lnum = index
		paint(lines, s.pinned and "釘選" or ("筆記 " .. f.dir:sub(#root + 1)), view)
	end
	local function close()
		remember()
		api.nvim_win_close(win, true)
	end
	local function back()
		remember()
		if reading then
			listing()
		elseif s.pinned then
			s.pinned = false
			listing()
		elseif #s.stack > 1 then
			table.remove(s.stack)
			listing()
		else
			close()
		end
	end
	local function enter()
		remember()
		if reading then
			local path, view = reading, s.views[reading]
			close()
			-- Never force a write or discard changes in the origin buffer.
			vim.cmd.edit({ args = { path }, magic = { file = false }, mods = { keepalt = true } })
			vim.fn.winrestview(view)
			return
		end
		local item = rows[api.nvim_win_get_cursor(win)[1]]
		if not item then
			return
		end
		if item.folder then
			table.insert(s.stack, { dir = item.path })
			listing()
			return
		end
		local ok, lines = pcall(snapshot, item.path)
		if not ok then
			vim.notify(tostring(lines), vim.log.levels.WARN)
			return
		end
		reading = item.path
		paint(lines, (vim.list_contains(s.pins, reading) and "★ " or "") .. item.label, s.views[reading])
	end
	local function pin()
		local item = rows[api.nvim_win_get_cursor(win)[1]]
		local path = reading or (item and not item.folder and item.path)
		if not path then
			return
		end
		remember()
		if vim.list_contains(s.pins, path) then
			for i, value in ipairs(s.pins) do
				if value == path then
					table.remove(s.pins, i)
					break
				end
			end
		else
			table.insert(s.pins, 1, path)
		end
		if reading then
			api.nvim_win_set_config(win, { title = " " .. (vim.list_contains(s.pins, path) and "★ " or "") .. vim.fs.basename(path) .. " " })
		else
			listing()
		end
	end
	local function map(key, action)
		vim.keymap.set("n", key, action, { buffer = buf, silent = true, nowait = true })
	end
	map("<CR>", enter)
	map("<Esc>", close)
	map("<BS>", back)
	map("<Space>", pin)
	map("<Tab>", function()
		remember()
		s.pinned = not s.pinned
		s.starred = s.starred or {}
		listing()
	end)
	for key, motion in pairs({ Up = "gk", Down = "gj", Left = "<C-u>", Right = "<C-d>" }) do
		map("<" .. key .. ">", function()
			vim.cmd.normal({ args = { vim.keycode(motion) }, bang = true })
		end)
	end
	api.nvim_create_autocmd("VimResized", {
		buffer = buf, callback = function()
			if api.nvim_win_is_valid(win) then
				api.nvim_win_set_config(win, geometry())
			end
		end,
	})
	listing()
end

return M
