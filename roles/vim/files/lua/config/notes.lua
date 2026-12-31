local api, fn, uv = vim.api, vim.fn, vim.uv
local search = require("config.notes_search")
local controller = require("config.notes_controller")
local M = {}
local sessions = {}
local function statefile(root)
	return vim.fs.joinpath(fn.stdpath("state"), "notes-" .. fn.sha256(root) .. ".json")
end
local function state(root)
	if sessions[root] then
		return sessions[root]
	end
	local name = statefile(root)
	local s = { recent = {}, pins = {}, views = {} }
	if vim.g.notes_persist ~= false and fn.filereadable(name) == 1 then
		local ok, data = pcall(function()
			return vim.json.decode(table.concat(fn.readfile(name)))
		end)
		if
			ok
			and type(data) == "table"
			and vim.islist(data.pins)
			and vim.islist(data.recent)
			and type(data.views) == "table"
		then
			s = data
		end
	end
	sessions[root] = s
	return s
end
local function persist(root, s)
	if vim.g.notes_persist == false then
		return
	end
	local dir = fn.stdpath("state")
	fn.mkdir(dir, "p", 448)
	local name = statefile(root)
	local tmp = name .. "." .. uv.hrtime()
	local ok = pcall(function()
		local fd = assert(uv.fs_open(tmp, "wx", 384))
		uv.fs_close(fd)
		assert(fn.writefile({ vim.json.encode(s) }, tmp) == 0)
		assert(uv.fs_rename(tmp, name))
	end)
	if not ok then
		fn.delete(tmp)
		vim.notify("未能儲存閱讀位置", vim.log.levels.WARN)
	end
end
local function remove(t, path)
	for i, v in ipairs(t) do
		if v == path then
			table.remove(t, i)
			return true
		end
	end
end
local function outline(lines)
	local rows, fence = {}, nil
	for i, line in ipairs(lines) do
		local mark = line:match("^%s*(```+)") or line:match("^%s*(~~~+)")
		if mark then
			if not fence then
				fence = mark
			elseif mark:sub(1, #fence) == fence then
				fence = nil
			end
		elseif not fence then
			local depth, title = line:match("^%s*(#+)%s+(.+)")
			if depth and #depth <= 6 then
				table.insert(rows, { label = string.rep("  ", #depth - 1) .. title, line = i })
			end
		end
	end
	return rows
end

local windows = {}
local function native(keys)
	api.nvim_feedkeys(vim.keycode(keys), "in", false)
end
local function menu(title, items, switch_menu, shortcut)
	require("config.gamepad").choose(title, items, switch_menu, shortcut)
end

function M.toggle_keys()
	local current = windows[api.nvim_get_current_win()]
	if current then
		current.toggle()
	end
end

local function notes_root()
	return uv.fs_realpath(vim.fs.normalize(vim.g.notes_root or "~/notes"))
end

function M.is_note(buf)
	local path = api.nvim_buf_get_name(buf)
	if vim.bo[buf].buftype ~= "" or not path:lower():match("%.md$") then
		return false
	end
	local root = notes_root()
	local dir = uv.fs_realpath(vim.fs.dirname(path))
	return root
		and dir
		and (dir == root or vim.fs.relpath(root, dir) ~= nil)
		and (not uv.fs_lstat(path) or uv.fs_realpath(path) == path)
end

function M.menu()
	if not M.is_note(0) then
		return vim.notify("請先開啟筆記目錄中的 Markdown 檔案", vim.log.levels.WARN)
	end
	M.open(true)
end

function M.open(current_note)
	local win = api.nvim_get_current_win()
	if api.nvim_win_get_config(win).relative ~= "" then
		return vim.notify("請在一般視窗開啟筆記")
	end
	if vim.bo.modified and vim.bo.bufhidden ~= "" and vim.bo.bufhidden ~= "hide" then
		return vim.notify("請先儲存目前的暫存內容")
	end
	if windows[win] then
		if current_note then
			return windows[win].menu()
		end
		return windows[win].home()
	end
	local root = notes_root()
	if not root or fn.isdirectory(root) ~= 1 then
		return vim.notify("請建立 ~/notes 或設定 g:notes_root", vim.log.levels.WARN)
	end
	local s = state(root)
	local function valid(path)
		return type(path) == "string"
			and vim.fs.relpath(root, path)
			and path:lower():match("%.md$")
			and uv.fs_realpath(path) == path
			and fn.filereadable(path) == 1
	end
	s.recent = vim.tbl_filter(valid, s.recent)
	s.pins = vim.tbl_filter(valid, s.pins)
	local home = api.nvim_create_buf(false, true)
	local session = {}
	windows[win] = session
	local group = api.nvim_create_augroup("NotesWindow" .. win, { clear = true })
	local notes, enabled = {}, true
	local detach, dispatch, show_home, open, capture
	local function switch(b)
		vim.cmd.buffer({ args = { tostring(b) }, mods = { hide = true, keepalt = true } })
	end
	vim.bo[home].buftype = "nofile"
	vim.bo[home].bufhidden = "hide"
	vim.bo[home].buflisted = false
	vim.bo[home].swapfile = false
	vim.bo[home].filetype = "notes-home"
	vim.bo[home].modifiable = false
	local function remember()
		local b = api.nvim_get_current_buf()
		if notes[b] then
			local path = api.nvim_buf_get_name(b)
			s.views[path] = fn.winsaveview()
			if valid(path) then
				remove(s.recent, path)
				table.insert(s.recent, 1, path)
				if #s.recent > 20 then
					table.remove(s.recent)
				end
			end
		end
	end
	local function leave()
		if api.nvim_get_current_win() ~= win then
			return
		end
		remember()
		if detach then
			local restore = detach
			detach = nil
			restore()
		end
	end
	local function enter()
		if api.nvim_get_current_win() ~= win or detach or not enabled then
			return
		end
		local b = api.nvim_get_current_buf()
		if notes[b] then
			detach = controller.attach(b, dispatch)
		end
	end
	local function cleanup()
		if windows[win] ~= session then
			return
		end
		windows[win] = nil
		api.nvim_del_augroup_by_id(group)
		persist(root, s)
		if api.nvim_buf_is_valid(home) and #fn.win_findbuf(home) == 0 then
			api.nvim_buf_delete(home, { force = false })
		end
	end
	local function exit()
		-- Keep the current Markdown buffer in place. No window or tab history.
		leave()
		if api.nvim_get_current_buf() == home then
			vim.cmd.enew({ mods = { keepalt = true, hide = true } })
		end
		cleanup()
	end
	function session.toggle()
		if not notes[api.nvim_get_current_buf()] then
			return
		end
		leave()
		enabled = not enabled
		enter()
		vim.notify(enabled and "筆記手把按鍵" or "原生按鍵 · :NotesKeys 恢復")
	end
	api.nvim_create_autocmd({ "WinLeave", "BufLeave" }, { group = group, callback = leave })
	api.nvim_create_autocmd({ "WinEnter", "BufEnter" }, { group = group, callback = enter })
	api.nvim_create_autocmd("WinClosed", {
		group = group,
		pattern = tostring(win),
		once = true,
		callback = function()
			vim.schedule(cleanup)
		end,
	})
	local function track(b, info)
		notes[b] = info
		enter()
	end
	open = function(item)
		assert(valid(item.path), "檔案已搬移或不在筆記目錄")
		local b = fn.bufadd(item.path)
		-- :buffer reuses modified text, native undo, filetype plugins and LSP.
		switch(b)
		vim.bo[b].buflisted = true
		track(b, { resume = item.resume })
		if item.line then
			api.nvim_win_set_cursor(win, { math.min(item.line, api.nvim_buf_line_count(b)), 0 })
			vim.cmd("normal! zvzz")
		elseif s.views[item.path] then
			fn.winrestview(s.views[item.path])
		end
		remember()
	end
	local function pick(mode)
		search.pick(root, win, open, mode)
	end
	local function list(title, paths)
		local items = {}
		for _, path in ipairs(paths) do
			if valid(path) then
				table.insert(items, { path = path, label = vim.fs.relpath(root, path) })
			end
		end
		local function resume()
			list(title, paths)
		end
		search.list(title, items, function(item)
			item.resume = resume
			open(item)
		end)
	end
	local function inbox()
		local dir = vim.fs.joinpath(root, "inbox")
		if uv.fs_realpath(dir) ~= dir then
			return vim.notify("收件匣是空的")
		end
		local paths = {}
		for name, kind in vim.fs.dir(dir) do
			if kind == "file" and name:lower():match("%.md$") and not name:match("^%.") then
				table.insert(paths, vim.fs.joinpath(dir, name))
			end
		end
		table.sort(paths, function(a, b)
			return a > b
		end)
		list("收件匣", paths)
	end
	local function back()
		local info = notes[api.nvim_get_current_buf()]
		if info.parent and api.nvim_buf_is_valid(info.parent) then
			switch(info.parent)
			fn.winrestview(info.view)
		else
			show_home()
			if info.resume then
				info.resume()
			end
		end
	end
	local function navigate(action)
		if not vim.bo.modified then
			return action()
		end
		menu("尚未儲存", {
			{ label = "繼續編輯", action = function() end },
			{
				label = "儲存後返回",
				action = function()
					vim.cmd.write()
					action()
				end,
			},
			{ label = "保留在 Buffer 並返回", action = action },
		})
	end
	capture = function(dir, lines)
		dir = dir or vim.fs.joinpath(root, "inbox")
		fn.mkdir(dir, "p", 448)
		assert(uv.fs_realpath(dir) == dir and (dir == root or vim.fs.relpath(root, dir)), "無效的筆記目錄")
		local parent = api.nvim_get_current_buf()
		local view = fn.winsaveview()
		local path
		local stamp = os.date("%Y%m%d-%H%M%S")
		for i = 0, 999 do
			local name = vim.fs.joinpath(dir, stamp .. (i == 0 and "" or "-" .. i) .. ".md")
			if not uv.fs_lstat(name) and fn.bufnr(name) == -1 then
				path = name
				break
			end
		end
		assert(path, "無可用檔名")
		vim.cmd.edit({ args = { path }, magic = { file = false }, mods = { hide = true, keepalt = true } })
		local b = api.nvim_get_current_buf()
		track(b, { new = true, parent = parent ~= home and parent or nil, view = view })
		if lines then
			api.nvim_buf_set_lines(b, 0, -1, false, lines)
		else
			native("i")
		end
	end
	local function pin()
		local path = api.nvim_buf_get_name(0)
		if not valid(path) then
			return vim.notify("請先儲存筆記")
		end
		local removed = remove(s.pins, path)
		if not removed then
			table.insert(s.pins, 1, path)
		end
		persist(root, s)
		vim.notify(removed and "已取消釘選" or "已釘選")
	end
	local function save()
		local info = notes[api.nvim_get_current_buf()]
		if info.new and not vim.bo.modified and fn.getline(1) == "" and fn.line("$") == 1 then
			return vim.notify("請先輸入內容")
		end
		vim.cmd.write()
		if info.new then
			info.new = false
			back()
		end
	end
	local function selection()
		local lines = fn.getregion(fn.getpos("v"), fn.getpos("."), { type = fn.mode() })
		menu("選取文字", {
			{
				label = "取代 (c)",
				reselect = true,
				action = function()
					native("c")
				end,
			},
			{
				label = "複製 (y)",
				reselect = true,
				action = function()
					native("y")
				end,
			},
			{
				label = "另存為新筆記",
				action = function()
					capture(nil, lines)
				end,
			},
			{
				label = "刪除 (d)",
				reselect = true,
				action = function()
					native("d")
				end,
			},
		})
	end
	local function actions()
		local browse = {
			label = "瀏覽其他筆記 (→ / l)",
			action = function()
				pick("files")
			end,
		}
		menu("筆記操作", {
			{ label = "儲存", action = save },
			browse,
			{ label = "搜尋筆記全文", action = function() pick() end },
			{ label = "筆記首頁", action = session.home },
			{
				label = "在下方新增段落",
				action = function()
					local row = fn.line(".")
					while row < fn.line("$") and not fn.getline(row + 1):match("^%s*$") do
						row = row + 1
					end
					api.nvim_win_set_cursor(0, { row, 0 })
					native("o<CR>")
				end,
			},
			{
				label = "行尾輸入 (A)",
				action = function()
					native("A")
				end,
			},
			{
				label = "選取文字 (v)",
				action = function()
					native("v")
				end,
			},
			{ label = "復原 (u)", action = vim.cmd.undo },
			{ label = "重做", action = vim.cmd.redo },
			{ label = "釘選／取消釘選", action = pin },
			{
				label = "快速記錄",
				action = function()
					capture()
				end,
			},
			{
				label = "在同一目錄新增",
				action = function()
					capture(vim.fs.dirname(api.nvim_buf_get_name(0)))
				end,
			},
			{ label = "原生按鍵 (:NotesKeys)", action = session.toggle },
			{ label = "手把選單 (Space)", action = require("config.gamepad").open },
		}, require("config.gamepad").open, browse)
	end
	local motion = { up = "gk", down = "gj", previous = "<C-u>", next = "<C-d>" }
	dispatch = function(action)
		if motion[action] then
			vim.cmd.normal({ args = { vim.keycode(motion[action]) }, bang = true })
		elseif action == "exit" then
			exit()
		elseif action == "back" then
			navigate(back)
		elseif action == "gamepad" then
			require("config.gamepad").open()
		elseif action == "actions" then
			actions()
		elseif action == "selection" then
			selection()
		elseif action == "insert" then
			if notes[api.nvim_get_current_buf()].new then
				save()
			else
				native("i")
			end
		elseif action == "outline" then
			search.list("章節大綱", outline(api.nvim_buf_get_lines(0, 0, -1, false)), function(h)
				api.nvim_win_set_cursor(win, { h.line, 0 })
				vim.cmd("normal! zvzz")
			end)
		end
	end
	local choices = {
		{
			"快速記錄",
			function()
				capture()
			end,
		},
		{
			"搜尋筆記",
			function()
				pick()
			end,
		},
		{
			"繼續閱讀",
			function()
				if s.recent[1] then
					open({ path = s.recent[1] })
				else
					pick("files")
				end
			end,
		},
		{
			"最近閱讀",
			function()
				list("最近閱讀", s.recent)
			end,
		},
		{
			"釘選筆記",
			function()
				list("釘選筆記", s.pins)
			end,
		},
		{ "收件匣", inbox },
		{
			"全部筆記",
			function()
				pick("files")
			end,
		},
		{
			"未儲存筆記",
			function()
				local items = {}
				for _, b in ipairs(api.nvim_list_bufs()) do
					local path = api.nvim_buf_get_name(b)
					local rel = vim.fs.relpath(root, path)
					if
						rel
						and rel:lower():match("%.md$")
						and api.nvim_buf_is_loaded(b)
						and vim.bo[b].buftype == ""
						and vim.bo[b].modified
					then
						table.insert(items, { label = rel, buf = b })
					end
				end
				search.list("未儲存筆記", items, function(item)
					if not api.nvim_buf_is_loaded(item.buf) then
						return
					end
					switch(item.buf)
					track(item.buf, notes[item.buf] or {})
				end)
			end,
		},
	}
	show_home = function()
		if api.nvim_get_current_buf() ~= home then
			switch(home)
		end
		persist(root, s)
		local labels = {}
		for i, c in ipairs(choices) do
			labels[i] = "  " .. c[1]
		end
		if s.recent[1] then
			labels[3] = labels[3] .. " · " .. vim.fs.relpath(root, s.recent[1])
		end
		vim.bo[home].modifiable = true
		api.nvim_buf_set_lines(home, 0, -1, false, labels)
		vim.bo[home].modifiable = false
		vim.wo.cursorline = true
		vim.wo.wrap = false
		api.nvim_win_set_cursor(win, { 1, 0 })
	end
	local function bind(keys, callback)
		for _, key in ipairs(keys) do
			vim.keymap.set("n", key, callback, { buffer = home, nowait = key ~= "<Space>", silent = true })
		end
	end
	bind({ "<CR>" }, function()
		choices[fn.line(".")][2]()
	end)
	bind({ "<Right>", "l" }, function()
		pick("files")
	end)
	bind({ "<Tab>" }, function()
		pick()
	end)
	bind({ "<Space>" }, function()
		capture()
	end)
	bind({ "<Space><Space>" }, require("config.gamepad").open, browse)
	session.menu = function()
		local b = api.nvim_get_current_buf()
		enabled = true
		track(b, notes[b] or {})
		actions()
	end
	session.home = function()
		enabled = true
		navigate(show_home)
	end
	bind({ "<Esc>", "<BS>", "<Left>", "h" }, exit)
	if current_note then
		session.menu()
	else
		show_home()
	end
end

return M
