local api, fn, uv = vim.api, vim.fn, vim.uv
local library = require("config.notes_library")
local index = require("config.notes_index")
local tools = require("config.notes_tools")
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

-- These keys also label the home screen, in display order.
local home_items = {
	{ "n", "快速記錄" },
	{ "c", "繼續閱讀" },
	{ "r", "最近閱讀" },
	{ "p", "釘選筆記" },
	{ "i", "收件匣" },
	{ "s", "搜尋全文" },
	{ "l", "標題／摘要／檔名" },
	{ "#", "標籤搜尋" },
	{ "D", "待辦清單" },
	{ "T", "從模板新增" },
	{ "z", "整理收件匣" },
	{ "e", "快速追加" },
	{ "g", "目前專案筆記" },
	{ "d", "今日筆記" },
	{ "u", "未儲存筆記" },
}
local note_items = {
	y = "插入筆記連結",
	f = "開啟筆記連結",
	V = "反向引用",
	x = "切換本行待辦",
	M = "搬移／改名",
	a = "在同一目錄新增",
	k = "切換手把與原生按鍵",
	m = "手把筆記選單",
	o = "章節大綱",
	q = "返回來源或筆記首頁",
	t = "釘選／取消釘選",
	w = "儲存並返回",
}

function M.excerpt(lines, first, last)
	local file = api.nvim_buf_get_name(0)
	local dir = library.project_dir(M.root())
	local name = vim.fs.relpath(dir, file) or fn.fnamemodify(file, ":~")
	local fence = "```"
	for ticks in table.concat(lines, "\n"):gmatch("```+") do
		if #ticks >= #fence then
			fence = ticks .. "`"
		end
	end
	local source = ("%s#L%d-L%d"):format(
		name ~= "" and name or "[未命名]",
		math.min(first, last),
		math.max(first, last)
	)
	local result = { "來源：" .. source:gsub("%c", " "), "", fence .. vim.bo.filetype }
	vim.list_extend(result, lines)
	table.insert(result, fence)
	return result
end

function M.setup()
	api.nvim_create_autocmd("TextChangedI", {
		group = api.nvim_create_augroup("NotesLinks", { clear = true }),
		pattern = "*.[mM][dD]",
		callback = function(ev)
			if fn.getline("."):sub(1, fn.col(".") - 1):sub(-2) == "[[" and M.is_note(ev.buf) then
				index.complete(M.root())
			end
		end,
	})
	api.nvim_create_autocmd("BufWritePost", {
		group = api.nvim_create_augroup("NotesLastEdit", { clear = true }),
		callback = function(ev)
			if M.is_note(ev.buf) then
				local root = M.root()
				local s = state(root)
				s.edited = api.nvim_buf_get_name(ev.buf)
				persist(root, s)
			end
		end,
	})
	api.nvim_create_user_command("NotesMenu", M.menu, { desc = note_items.m, force = true })
	api.nvim_create_user_command("NotesKeys", function()
		M.open("k")
	end, { desc = note_items.k, force = true })
	api.nvim_create_user_command("NotesBrowse", function()
		M.open()
	end, { desc = "瀏覽本機筆記", force = true })
	local function bind(key, label)
		vim.keymap.set("n", "<leader>n" .. key, function()
			M.open(key)
		end, { desc = label })
	end
	bind("b", "筆記首頁")
	vim.keymap.set("n", "<leader>nj", "<Cmd>call EditTodayNote()<CR>", { desc = "開啟今日筆記" })
	for _, item in ipairs(home_items) do
		if item[1] ~= "d" then
			bind(item[1], item[2])
		end
	end
	for key, label in pairs(note_items) do
		bind(key, label)
	end
	local function visual(key, label)
		vim.keymap.set("x", "<leader>n" .. key, function()
			local lines = fn.getregion(fn.getpos("v"), fn.getpos("."), { type = fn.mode() })
			if key == "e" then
				lines = M.excerpt(lines, fn.line("v"), fn.line("."))
			end
			vim.cmd.normal({ args = { vim.keycode("<Esc>") }, bang = true })
			M.open(key, lines)
		end, { desc = label })
	end
	visual("n", "選取文字另存新筆記")
	visual("e", "追加選取文字與來源")
	visual("s", "搜尋選取文字")
end

function M.root()
	local path = vim.fs.normalize(vim.g.notes_root or "~/notes")
	return uv.fs_realpath(path) or path
end

function M.is_note(buf)
	local path = api.nvim_buf_get_name(buf)
	if vim.bo[buf].buftype ~= "" or not path:lower():match("%.md$") then
		return false
	end
	local root = M.root()
	local dir = uv.fs_realpath(vim.fs.dirname(path))
	return dir
		and (dir == root or vim.fs.relpath(root, dir) ~= nil)
		and (not uv.fs_lstat(path) or uv.fs_realpath(path) == path)
end

function M.menu()
	M.open("m")
end

function M.open(key, lines, gamepad)
	if note_items[key] and not M.is_note(0) then
		return vim.notify("請先開啟筆記目錄中的 Markdown 檔案", vim.log.levels.WARN)
	end
	local win = api.nvim_get_current_win()
	if api.nvim_win_get_config(win).relative ~= "" then
		return vim.notify("請在一般視窗開啟筆記")
	end
	if vim.bo.modified and vim.bo.bufhidden ~= "" and vim.bo.bufhidden ~= "hide" then
		return vim.notify("請先儲存目前的暫存內容")
	end
	if windows[win] then
		return windows[win].run(key, lines, gamepad)
	end
	local root = M.root()
	if root ~= "" and not uv.fs_lstat(root) then
		return menu("尚無筆記目錄", {
			{
				label = "建立 " .. fn.fnamemodify(root, ":~"),
				action = function()
					fn.mkdir(root, "p", 448)
					if fn.isdirectory(root) == 1 then
						M.open(key, lines, gamepad)
					end
				end,
			},
			{ label = "取消", action = function() end },
		})
	end
	if fn.isdirectory(root) ~= 1 then
		return vim.notify("無法開啟筆記目錄 " .. root, vim.log.levels.WARN)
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
	local notes, enabled = {}, false
	local home_origin, project_dir
	local detach, dispatch, show_home, open, capture
	local hints = controller.hints(win, group)
	local function switch(b)
		-- Keyboard navigation participates in native Ctrl-^ / Alt+D history.
		local keep = enabled or b == home or api.nvim_get_current_buf() == home
		vim.cmd.buffer({ args = { tostring(b) }, mods = { hide = true, keepalt = keep } })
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
			hints(false)
			restore()
		end
	end
	local function set_keys(value)
		if value ~= nil and value ~= enabled then
			leave()
			enabled = value
		end
	end
	local function enter()
		if api.nvim_get_current_win() ~= win or detach or not enabled then
			return
		end
		local b = api.nvim_get_current_buf()
		if notes[b] then
			detach = controller.attach(b, dispatch)
			hints(true)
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
		-- Exiting while reading always leaves the current Markdown buffer in place.
		leave()
		if api.nvim_get_current_buf() == home then
			if not enabled and home_origin and api.nvim_buf_is_valid(home_origin) then
				switch(home_origin)
			else
				vim.cmd.enew({ mods = { keepalt = true, hide = true } })
			end
		end
		cleanup()
	end
	function session.toggle()
		if not notes[api.nvim_get_current_buf()] then
			return
		end
		set_keys(not enabled)
		enter()
		vim.notify(enabled and "筆記手把按鍵" or "原生按鍵 · :NotesKeys 恢復")
	end
	api.nvim_create_autocmd({ "WinLeave", "BufLeave" }, { group = group, callback = leave })
	api.nvim_create_autocmd({ "WinEnter", "BufEnter" }, { group = group, callback = enter })
	-- Native keyboard editing may end with :qa without visiting home again.
	api.nvim_create_autocmd("VimLeavePre", {
		group = group,
		callback = function()
			if api.nvim_get_current_win() == win then
				remember()
			end
			persist(root, s)
		end,
	})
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
	open = function(item, keys)
		assert(valid(item.path), "檔案已搬移或不在筆記目錄")
		set_keys(keys)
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
	local function pick(mode, keys, query)
		search.pick(root, win, function(item)
			open(item, keys)
		end, mode, query)
	end
	local function list(title, paths, keys)
		local items = {}
		for _, path in ipairs(paths) do
			if valid(path) then
				table.insert(items, library.item(root, path, fn.bufnr(path)))
			end
		end
		if #items == 1 then
			return open(items[1], keys)
		end
		local function resume()
			list(title, paths, keys)
		end
		search.list(title, items, function(item)
			item.resume = resume
			open(item, keys)
		end)
	end
	local function inbox(keys, select)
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
		if not select then
			return list("收件匣", paths, keys)
		end
		local items = vim.tbl_map(function(path)
			return library.item(root, path, fn.bufnr(path))
		end, paths)
		if #items == 1 then
			return select(items[1])
		end
		search.list("待整理筆記", items, select)
	end
	local function back()
		local b = api.nvim_get_current_buf()
		local info = notes[b]
		if info.jump or (info.append and not vim.b.notes_capture) then
			notes[b] = info.previous or {}
		end
		if info.parent and api.nvim_buf_is_valid(info.parent) then
			switch(info.parent)
			fn.winrestview(info.view)
		else
			if not enabled and not home_origin then
				home_origin = api.nvim_get_current_buf()
			end
			show_home()
			if info.resume then
				info.resume()
			end
		end
	end
	local function write()
		-- A native full-path write message can block small screens on hit-enter.
		local prior = vim.o.shortmess
		vim.opt.shortmess:append("t")
		local ok, err = pcall(vim.cmd.write)
		vim.o.shortmess = prior
		if not ok then
			vim.notify(tostring(err), vim.log.levels.ERROR)
			return false
		end
		if vim.bo.modified then
			vim.notify("仍有未儲存變更", vim.log.levels.WARN)
			return false
		end
		api.nvim_echo({ { "已儲存" } }, false, {})
		return true
	end
	-- Dismissing a fresh append must not leave an empty timestamp in the note.
	local function cancel_blank()
		local b = api.nvim_get_current_buf()
		local info = notes[b]
		if not (info and info.blank_tick and vim.b.notes_capture) then
			return false
		end
		if info.blank_tick ~= api.nvim_buf_get_changedtick(b) then
			return false
		end
		vim.cmd("silent undo")
		api.nvim_del_autocmd(info.write_hook)
		vim.b.notes_capture = nil
		back()
		return true
	end
	local function navigate(action)
		if not vim.bo.modified then
			return action()
		end
		menu("尚未儲存", {
			{
				label = "儲存後返回 (w)",
				key = "w",
				action = function()
					if write() then
						action()
					end
				end,
			},
			{ label = "保留在 Buffer 並返回 (b)", key = "b", action = action },
			{ label = "繼續編輯 (c)", key = "c", action = function() end },
		})
	end
	local function mark_capture(b)
		vim.b[b].notes_capture = true
		-- The draft can outlive this window, and :write also finishes it.
		return api.nvim_create_autocmd("BufWritePost", {
			buffer = b,
			once = true,
			callback = function()
				vim.b[b].notes_capture = nil
			end,
		})
	end
	capture = function(dir, lines, keys)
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
		set_keys(keys)
		vim.cmd.edit({
			args = { path },
			magic = { file = false },
			mods = { hide = true, keepalt = enabled or parent == home },
		})
		local b = api.nvim_get_current_buf()
		mark_capture(b)
		track(b, { parent = parent ~= home and parent or nil, view = view })
		if lines then
			api.nvim_buf_set_lines(b, 0, -1, false, lines)
		else
			native("i")
		end
	end
	local function target(path, keys, adding, lines)
		local ok, template = pcall(library.prepare, root, path, adding)
		if not ok then
			return vim.notify(tostring(template), vim.log.levels.WARN)
		end
		local parent, view = api.nvim_get_current_buf(), fn.winsaveview()
		local b = fn.bufadd(path)
		if adding and vim.bo[b].modified then
			return vim.notify("目標筆記有未儲存內容，請先儲存", vim.log.levels.WARN)
		end
		if not adding and valid(path) then
			return open({ path = path }, keys)
		end
		set_keys(keys)
		switch(b)
		vim.bo[b].buflisted = true
		if not adding then
			return track(b, notes[b] or {})
		end
		local empty = fn.line("$") == 1 and fn.getline(1) == ""
		local start = empty and 0 or fn.line("$")
		local block = template or {}
		if (#block > 0 and block[#block] ~= "") or (not empty and fn.getline("$") ~= "") then
			table.insert(block, "")
		end
		vim.list_extend(block, { os.date("## %Y-%m-%d %H:%M"), "" })
		vim.list_extend(block, lines or { "" })
		api.nvim_buf_set_lines(b, start, -1, false, block)
		local info = { parent = parent, view = view, append = true, previous = notes[b], write_hook = mark_capture(b) }
		if not lines then
			info.blank_tick = api.nvim_buf_get_changedtick(b)
		end
		track(b, info)
		api.nvim_win_set_cursor(win, { fn.line("$"), 0 })
		if not lines then
			native("i")
		end
	end
	local function append(keys, lines)
		local function destination(label, key, path)
			return {
				label = label .. " (" .. key .. ")",
				key = key,
				action = function()
					target(path, keys, true, lines)
				end,
			}
		end
		local items = {
			destination("專案 · " .. vim.fs.basename(project_dir), "g", library.project(root, project_dir)),
			destination("今日筆記", "d", library.today(root)),
		}
		if valid(s.edited) then
			table.insert(items, destination("上次編輯 · " .. library.describe(s.edited).title, "r", s.edited))
		end
		table.insert(items, {
			label = "選擇其他筆記 (f)",
			key = "f",
			action = function()
				search.pick(root, win, function(item)
					target(item.path, keys, true, lines)
				end, "files")
			end,
		})
		menu("快速追加", items)
	end

	local function move_menu()
		local b = api.nvim_get_current_buf()
		local src = api.nvim_buf_get_name(b)
		if not valid(src) then
			return vim.notify("請先儲存筆記", vim.log.levels.WARN)
		end
		local function apply(name, rows)
			if not name or name == "" or api.nvim_get_current_buf() ~= b or api.nvim_buf_get_name(b) ~= src then
				return
			end
			local ok, path = pcall(index.move, root, b, name, rows)
			if not ok then
				return vim.notify(tostring(path), vim.log.levels.WARN)
			end
			for _, paths in ipairs({ s.recent, s.pins }) do
				for i, old in ipairs(paths) do
					if old == src then
						paths[i] = path
					end
				end
			end
			s.views[path], s.views[src] = s.views[src], nil
			if s.edited == src then
				s.edited = path
			end
			notes[b].resume = nil
			persist(root, s)
			vim.notify("已移至 " .. vim.fs.relpath(root, path))
		end
		local function move(name)
			if not name or name == "" then
				return
			end
			local rows = index.references(index.read(root), src)
			local function confirm()
				apply(name, rows)
			end
			if #rows > 0 then
				return tools.preview(rows, name, confirm, move_menu)
			end
			confirm()
		end
		local items = {}
		local suggested = library.suggest(src)
		for _, dir in ipairs({ "knowledge", "projects", "runbooks", "archive", "inbox" }) do
			local name = dir .. "/" .. suggested
			local key = dir == "knowledge" and "n" or dir:sub(1, 1)
			table.insert(items, {
				label = "(" .. key .. ") " .. name,
				key = key,
				action = function()
					move(name)
				end,
			})
		end
		table.insert(items, {
			label = "自訂相對路徑／改名 (e)",
			key = "e",
			action = function()
				vim.ui.input({ prompt = "筆記路徑 ", default = vim.fs.relpath(root, src) }, move)
			end,
		})
		menu("搬移／改名", items)
	end
	local function organize(keys)
		if vim.fs.dirname(api.nvim_buf_get_name(0)) == vim.fs.joinpath(root, "inbox") and M.is_note(0) then
			notes[api.nvim_get_current_buf()] = notes[api.nvim_get_current_buf()] or {}
			return move_menu()
		end
		inbox(keys, function(item)
			open(item, keys)
			move_menu()
		end)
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
	local function save(return_after)
		if cancel_blank() then
			return
		end
		local new = vim.b.notes_capture
		if new and not vim.bo.modified and fn.getline(1) == "" and fn.line("$") == 1 then
			return vim.notify("請先輸入內容")
		end
		if write() and (new or return_after) then
			back()
		end
	end
	local function selection()
		local lines = fn.getregion(fn.getpos("v"), fn.getpos("."), { type = fn.mode() })
		local excerpt = M.excerpt(lines, fn.line("v"), fn.line("."))
		menu("選取文字", {
			{
				label = "取代 (c)",
				key = "c",
				reselect = true,
				action = function()
					native("c")
				end,
			},
			{
				label = "複製 (y)",
				key = "y",
				reselect = true,
				action = function()
					native("y")
				end,
			},
			{
				label = "另存為新筆記 (n)",
				key = "n",
				action = function()
					capture(nil, lines)
				end,
			},
			{
				label = "追加到筆記 (e)",
				key = "e",
				action = function()
					append(true, excerpt)
				end,
			},
			{
				label = "刪除 (d)",
				key = "d",
				reselect = true,
				action = function()
					native("d")
				end,
			},
		})
	end
	local actions
	local function related(key, keys)
		local source, view = api.nvim_get_current_buf(), fn.winsaveview()
		local parent = M.is_note(source) and keys and actions or nil
		local function jump(item, row, col)
			local buf = item.buf or fn.bufadd(item.path)
			if
				not valid(item.path) and not (api.nvim_buf_is_loaded(buf) and api.nvim_buf_get_name(buf) == item.path)
			then
				return vim.notify("找不到筆記：" .. item.rel, vim.log.levels.WARN)
			end
			set_keys(keys)
			switch(buf)
			vim.bo[buf].buflisted = true
			track(buf, { jump = true, parent = source, view = view, previous = notes[buf] })
			if row then
				api.nvim_win_set_cursor(win, { row, col })
				vim.cmd("normal! zvzz")
			end
			remember()
		end
		if key == "T" then
			return tools.templates(root, project_dir, function(lines)
				capture(nil, lines, keys)
			end, parent)
		end
		if key == "y" then
			return tools.insert(index.names(root), parent)
		end
		local browse = ({ f = tools.follow, V = tools.backlinks, ["#"] = tools.tags, D = tools.tasks })[key]
		browse(index.read(root), jump, parent)
	end
	local function tool(key, label)
		return {
			label = label .. " (" .. key .. ")",
			key = key,
			action = function()
				related(key, true)
			end,
		}
	end
	actions = function()
		local browse = {
			label = "瀏覽其他筆記 (→ / l)",
			action = function()
				pick("files")
			end,
		}
		menu("筆記操作", {
			{ label = "儲存 (w)", key = "w", action = save },
			{
				label = "行尾輸入 (A)",
				key = "A",
				action = function()
					native("A")
				end,
			},
			{
				label = "選取文字 (v)",
				key = "v",
				action = function()
					-- Finish the native selection before which-key opens its visual popup.
					native("v<Ignore>")
				end,
			},
			{
				label = "在下方新增段落 (o)",
				key = "o",
				action = function()
					local row = fn.line(".")
					while row < fn.line("$") and not fn.getline(row + 1):match("^%s*$") do
						row = row + 1
					end
					api.nvim_win_set_cursor(0, { row, 0 })
					native("o<CR>")
				end,
			},
			{ label = "復原 (u)", key = "u", action = vim.cmd.undo },
			{ label = "重做 (Ctrl-R)", key = "<C-r>", action = vim.cmd.redo },
			browse,
			{
				label = "搜尋筆記全文 (Tab)",
				key = "<Tab>",
				action = function()
					pick()
				end,
			},
			{ label = "釘選／取消釘選 (t)", key = "t", action = pin },
			{
				label = "在同一目錄新增 (a)",
				key = "a",
				action = function()
					capture(vim.fs.dirname(api.nvim_buf_get_name(0)))
				end,
			},
			{
				label = "快速追加 (e)",
				key = "e",
				action = function()
					append(true)
				end,
			},
			{
				label = "整理收件匣 (z)",
				key = "z",
				action = function()
					organize(true)
				end,
			},
			tool("f", note_items.f),
			tool("y", note_items.y),
			tool("V", "反向引用"),
			tool("#", "標籤搜尋"),
			tool("T", "從模板新增"),
			tool("D", "待辦清單"),
			{ label = "切換本行待辦 (x)", key = "x", action = index.toggle },
			{ label = "搬移／改名 (M)", key = "M", action = move_menu },
			{ label = "原生按鍵 (:NotesKeys)", action = session.toggle },
			{ label = "手把選單 (Space)", action = require("config.gamepad").open },
			require("config.gamepad").alt_d_item(),
			{ label = "筆記首頁 (b)", key = "b", action = session.home },
			{
				label = "快速記錄 (n)",
				key = "n",
				action = function()
					capture()
				end,
			},
		}, require("config.gamepad").open, browse)
	end
	local motion = { up = "gk", down = "gj", previous = "<C-u>", next = "<C-d>" }
	dispatch = function(action)
		if motion[action] then
			vim.cmd.normal({ args = { vim.keycode(motion[action]) }, bang = true })
		elseif action == "exit" then
			exit()
		elseif action == "back" then
			if not cancel_blank() then
				navigate(back)
			end
		elseif action == "gamepad" then
			require("config.gamepad").open()
		elseif action == "actions" then
			actions()
		elseif action == "selection" then
			selection()
		elseif action == "insert" then
			if vim.b.notes_capture then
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
	local function drafts(keys)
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
				table.insert(items, library.item(root, path, b))
			end
		end
		local function resume_draft(item)
			if not api.nvim_buf_is_loaded(item.buf) then
				return
			end
			set_keys(keys)
			switch(item.buf)
			track(item.buf, notes[item.buf] or {})
		end
		if #items == 1 then
			return resume_draft(items[1])
		end
		search.list("未儲存筆記", items, resume_draft)
	end
	local choices = {
		n = function(keys, selection)
			capture(nil, selection, keys)
		end,
		c = function(keys)
			if s.recent[1] and valid(s.recent[1]) then
				open({ path = s.recent[1] }, keys)
			else
				pick("files", keys)
			end
		end,
		r = function(keys)
			list("最近閱讀", s.recent, keys)
		end,
		p = function(keys)
			list("釘選筆記", s.pins, keys)
		end,
		i = inbox,
		g = function(keys)
			target(library.project(root, project_dir), keys)
		end,
		d = function(keys)
			target(library.today(root), keys)
		end,
		e = append,
		z = organize,
		s = function(keys, selection)
			pick("live_grep", keys, selection and table.concat(selection, " "))
		end,
		l = function(keys)
			pick("files", keys)
		end,
		u = drafts,
	}
	for _, key in ipairs({ "#", "T", "D" }) do
		choices[key] = function(keys)
			related(key, keys)
		end
	end
	show_home = function()
		if api.nvim_get_current_buf() ~= home then
			switch(home)
		end
		persist(root, s)
		local labels = {}
		local hints = {
			n = "Enter / Space",
			s = "Tab 或 /",
			l = "→",
			g = vim.fs.basename(project_dir),
			d = os.date("%Y-%m-%d"),
		}
		if s.recent[1] then
			hints.c = library.item(root, s.recent[1], fn.bufnr(s.recent[1])).label
		end
		for i, item in ipairs(home_items) do
			local shortcut, label = unpack(item)
			local hint = hints[shortcut]
			labels[i] = ("  [%s]  %s%s"):format(shortcut, label, hint and "  ·  " .. hint or "")
		end
		vim.bo[home].modifiable = true
		api.nvim_buf_set_lines(home, 0, -1, false, labels)
		vim.bo[home].modifiable = false
		local wo = vim.wo[win][0]
		wo.winbar = enabled and " 筆記  ↑↓ 選擇 · Enter 開啟 · Esc 離開"
			or " 筆記  j/k 選擇 · Enter 開啟 · q 返回"
		wo.cursorline = true
		wo.number = false
		wo.relativenumber = false
		wo.signcolumn = "no"
		wo.spell = false
		wo.wrap = false
		api.nvim_win_set_cursor(win, { 1, 0 })
	end
	local function bind(keys, callback)
		for _, key in ipairs(keys) do
			vim.keymap.set("n", key, callback, { buffer = home, nowait = key ~= "<Space>", silent = true })
		end
	end
	local function move(delta)
		api.nvim_win_set_cursor(win, { (fn.line(".") - 1 + delta) % #home_items + 1, 0 })
	end
	bind({ "<Up>", "k" }, function()
		move(-1)
	end)
	bind({ "<Down>", "j" }, function()
		move(1)
	end)
	bind({ "<CR>" }, function()
		choices[home_items[fn.line(".")][1]](enabled)
	end)
	bind({ "<LeftMouse>" }, function()
		local pos = fn.getmousepos()
		-- Below the list the position clamps to the last item, so compare rows.
		if pos.winid == win and fn.screenpos(win, pos.line, 1).row == pos.screenrow then
			return choices[home_items[pos.line][1]](enabled)
		end
		native("<LeftMouse>")
	end)
	for _, item in ipairs(home_items) do
		local shortcut = item[1]
		bind({ shortcut }, function()
			choices[shortcut](enabled)
		end)
	end
	bind({ "<Right>" }, function()
		choices.l(enabled)
	end)
	bind({ "<Tab>", "/" }, function()
		choices.s(enabled)
	end)
	bind({ "<Space>" }, function()
		choices.n(enabled)
	end)
	bind({ "<Space><Space>" }, require("config.gamepad").open)
	bind({ "<Esc>", "<BS>", "<Left>", "h", "q" }, exit)
	function session.home()
		session.run()
	end
	function session.run(action, selection, gamepad)
		project_dir = library.project_dir(root, vim.w[win].notes_project_dir)
		vim.w[win].notes_project_dir = project_dir
		local b = api.nvim_get_current_buf()
		if not action or action == "b" then
			local function browse()
				if b ~= home then
					home_origin = b
				end
				set_keys(action == nil)
				show_home()
			end
			if notes[b] then
				return navigate(browse)
			end
			return browse()
		end
		if choices[action] then
			if b ~= home and not notes[b] then
				home_origin = b
			end
			return choices[action](gamepad == true, selection)
		end
		-- Directly edited notes need no reopen, nor controller maps for
		-- keyboard-only actions such as outline and pin.
		local tracked = notes[b] ~= nil
		notes[b] = notes[b] or {}
		if not tracked and action ~= "m" and action ~= "k" then
			set_keys(false)
		end
		if action == "k" and tracked then
			session.toggle()
		elseif action == "m" or action == "k" then
			set_keys(true)
			enter()
			if action == "m" then
				actions()
			end
		elseif action == "x" then
			index.toggle()
		elseif action == "M" then
			move_menu()
		elseif action == "o" then
			dispatch("outline")
		elseif action == "t" then
			pin()
		elseif action == "q" then
			if not cancel_blank() then
				navigate(back)
			end
		elseif action == "w" then
			save(true)
		elseif action == "a" then
			capture(vim.fs.dirname(api.nvim_buf_get_name(b)), nil, false)
		else
			related(action, enabled)
		end
	end
	session.run(key, lines, gamepad)
end

return M
