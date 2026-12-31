local api, fn, uv = vim.api, vim.fn, vim.uv
local store = require("config.notes_store")
local edit = require("config.notes_edit")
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
local function geometry()
	local w = math.max(1, math.min(94, vim.o.columns - 4))
	return {
		relative = "editor",
		row = 1,
		col = math.max(0, math.floor((vim.o.columns - w - 2) / 2)),
		width = w,
		height = math.max(1, vim.o.lines - 6),
	}
end

function M.open()
	local root = uv.fs_realpath(vim.fs.normalize(vim.g.notes_root or "~/notes"))
	if not root or fn.isdirectory(root) ~= 1 then
		return vim.notify("請建立 ~/notes 或設定 g:notes_root", vim.log.levels.WARN)
	end
	local s = state(root)
	local function valid(path)
		return type(path) == "string" and path:sub(1, #root + 1) == root .. "/" and uv.fs_realpath(path) == path
	end
	s.recent = vim.tbl_filter(valid, s.recent)
	s.pins = vim.tbl_filter(valid, s.pins)
	local buf = api.nvim_create_buf(false, true)
	vim.bo[buf].bufhidden = "wipe"
	vim.bo[buf].modeline = false
	vim.bo[buf].undolevels = -1
	vim.bo[buf].filetype = "notes-browser"
	local win = api.nvim_open_win(
		buf,
		true,
		vim.tbl_extend("force", geometry(), { style = "minimal", border = "single", title = " 筆記 " })
	)
	local opt = vim.wo[win]
	opt.spell = false
	opt.cursorlineopt = "line"
	opt.linebreak = true
	opt.breakindent = true
	opt.smoothscroll = true
	opt.scrolloff = 0
	local ui, stack = {}, {}
	local home, open, listing, search, actions
	local function top()
		return stack[#stack]
	end
	local function rel(path)
		return path:sub(#root + 2)
	end
	local function display(path)
		local label = rel(path)
		local stat = label:match("^inbox/") and uv.fs_lstat(path)
		if stat and stat.type == "file" and stat.size <= 4194304 and uv.fs_realpath(path) == path then
			local ok, lines = pcall(fn.readfile, path, "", 1)
			if ok and lines[1] and lines[1] ~= "" then
				label = fn.strcharpart(lines[1], 0, 32) .. " · " .. label
			end
		end
		return label
	end
	local function remember()
		local p = top()
		if not p then
			return
		end
		p.view = fn.winsaveview()
		if p.doc then
			s.views[p.doc.path] = p.view
		end
	end
	function ui.caption(p)
		local title = p.title
		if p.doc then
			title = (vim.list_contains(s.pins, p.doc.path) and "★ " or "")
				.. fn.fnamemodify(p.doc.path, ":t")
				.. "  "
				.. math.floor(100 * fn.line(".") / fn.line("$"))
				.. "%"
		end
		local hint = p.hint or "↑↓ 選擇  Enter 開啟  BS 返回  Esc 首頁"
		if api.nvim_win_get_width(win) < 42 then
			hint = hint:gsub("  ", " "):gsub("方向鍵移動 ", "")
		end
		api.nvim_win_set_config(win, { title = " " .. title .. " ", footer = " " .. hint .. " " })
	end
	function ui.render()
		local p = top()
		local lines = p.lines
		if p.home then
			p.rows[3].label = "繼續閱讀" .. (s.recent[1] and " · " .. display(s.recent[1]) or "")
		end
		if p.rows then
			lines = {}
			for i, item in ipairs(p.rows) do
				local prefix = item.folder and "▸ "
					or (item.path and vim.list_contains(s.pins, item.path) and "★ " or "  ")
				lines[i] = prefix .. item.label
			end
			if #lines == 0 then
				lines[1] = p.empty or "沒有項目 · BS 返回"
			end
		end
		api.nvim_buf_clear_namespace(buf, -1, 0, -1)
		vim.bo[buf].modifiable = true
		api.nvim_buf_set_lines(buf, 0, -1, false, lines)
		vim.bo[buf].modifiable = false
		opt.wrap = not p.rows
		opt.cursorline = p.rows ~= nil
		fn.winrestview(p.view or { lnum = p.row or 1, col = 0, topline = p.row or 1, leftcol = 0, skipcol = 0 })
		if p.paint then
			p.paint()
		else
			ui.caption(p)
		end
	end
	function ui.push(p)
		remember()
		table.insert(stack, p)
		ui.render()
	end
	local function close()
		remember()
		persist(root, s)
		api.nvim_win_close(win, true)
	end
	function ui.pop()
		if #stack == 1 then
			return close()
		end
		remember()
		table.remove(stack)
		local p = top()
		if p.refresh then
			local old = p.rows[p.view.lnum]
			p.refresh()
			if old then
				for i, item in ipairs(p.rows) do
					if old.path == item.path then
						p.view.lnum = i
						break
					end
				end
			end
		end
		ui.render()
	end
	function ui.menu(title, labels, action)
		local rows = {}
		for _, v in ipairs(labels) do
			table.insert(rows, { label = v })
		end
		ui.push({
			title = title,
			rows = rows,
			menu = true,
			select = function(_, i)
				ui.pop()
				action(i)
			end,
		})
	end
	function ui.motion(k, fix)
		local moves = fix and { Left = "h", Right = "l", Up = "k", Down = "j" }
			or { Left = "<C-u>", Right = "<C-d>", Up = "gk", Down = "gj" }
		vim.cmd.normal({ args = { vim.keycode(moves[k]) }, bang = true })
	end
	local function pin(path)
		if not remove(s.pins, path) then
			table.insert(s.pins, 1, path)
		end
		persist(root, s)
		remember()
		ui.render()
	end
	local function track(path)
		remove(s.recent, path)
		table.insert(s.recent, 1, path)
		if #s.recent > 20 then
			table.remove(s.recent)
		end
	end
	function ui.capture(initial, dir)
		edit.start(ui, {
			title = dir and "新增筆記 · " .. rel(dir) or "快速記錄 · 收件匣",
			lines = initial,
			auto = not initial,
			accept = function(lines)
				local path = store.create(root, lines, dir)
				track(path)
				ui.pop()
				persist(root, s)
				vim.notify("已儲存 " .. rel(path))
			end,
		})
	end
	local function paragraph(p, append, selecting)
		local lines = p.lines
		local first, last = fn.line("."), fn.line(".")
		if not lines[first]:match("^%s*$") then
			while first > 1 and not lines[first - 1]:match("^%s*$") do
				first = first - 1
			end
			while last < #lines and not lines[last + 1]:match("^%s*$") do
				last = last + 1
			end
		end
		if selecting then
			first, last = 1, #lines
		end
		local row = fn.line(".") - first + 1
		if append then
			first = last + 1
			row = 1
		end
		local draft = append and { "" } or vim.list_slice(lines, first, last)
		edit.start(ui, {
			title = selecting and "跨段選取" or append and "下方新增段落" or "編輯段落",
			lines = draft,
			row = row,
			auto = append,
			selecting = selecting,
			copy = function(text)
				local path = store.create(root, text)
				track(path)
				ui.pop()
				vim.notify("已另存 " .. rel(path))
			end,
			accept = function(text)
				if not append and vim.deep_equal(text, draft) then
					ui.pop()
					return
				end
				local out = {}
				for i = 1, first - 1 do
					table.insert(out, lines[i])
				end
				if append and lines[last] ~= "" then
					table.insert(out, "")
				end
				local pos = #out + math.min(row, #text)
				vim.list_extend(out, text)
				for i = last + 1, #lines do
					table.insert(out, lines[i])
				end
				store.save(p.doc, out)
				p.doc = store.read(p.doc.path)
				p.lines = p.doc.lines
				p.view = { lnum = pos, col = 0 }
				ui.pop()
				vim.notify("已儲存段落")
			end,
		})
	end
	local function headings(p)
		local rows = outline(p.lines)
		local row = 1
		for i, h in ipairs(rows) do
			if h.line <= fn.line(".") then
				row = i
			end
		end
		ui.push({
			title = "章節大綱",
			rows = rows,
			row = row,
			outline = true,
			empty = "沒有標題 · BS 返回",
			select = function(h)
				p.view = { lnum = h.line, col = 0, topline = h.line }
				ui.pop()
			end,
		})
	end
	actions = function(p)
		ui.menu("段落操作", {
			"下方新增段落",
			"編輯目前段落",
			"選取文字",
			"快速記錄",
			"釘選／取消釘選",
			"原生 Neovim 開檔",
		}, function(i)
			if i == 1 then
				paragraph(p, true)
			elseif i == 2 or i == 3 then
				paragraph(p, false, i == 3)
			elseif i == 4 then
				ui.capture()
			elseif i == 5 then
				pin(p.doc.path)
			else
				local view = fn.winsaveview()
				close()
				vim.cmd.edit({ args = { p.doc.path }, magic = { file = false } })
				fn.winrestview(view)
			end
		end)
	end
	open = function(item)
		local path = item.path
		assert(valid(path), "檔案已搬移或不在筆記目錄")
		local doc = store.read(path)
		track(path)
		local p = {
			doc = doc,
			lines = doc.lines,
			view = not item.line and s.views[path] or nil,
			row = item.line,
			hint = "Tab 大綱  Space 操作  Enter 編輯  BS 返回",
		}
		p.key = function(k)
			if k == "Tab" then
				headings(p)
			elseif k == "Space" then
				actions(p)
			elseif k == "CR" then
				paragraph(p, false)
			elseif k == "BS" then
				ui.pop()
			elseif k == "Esc" then
				home()
			else
				ui.motion(k)
				ui.caption(p)
			end
		end
		ui.push(p)
	end
	listing = function(dir, title, paths)
		local p = { title = title, dir = dir, hint = "Enter 開啟  Space 操作  Tab 搜尋  BS 返回" }
		local function refresh()
			p.rows = {}
			if paths then
				for _, path in ipairs(paths) do
					table.insert(p.rows, { path = path, label = display(path) })
				end
			else
				if uv.fs_realpath(dir) == dir then
					p.rows = store.scan(dir)
				end
				if dir == vim.fs.joinpath(root, "inbox") then
					for _, item in ipairs(p.rows) do
						if not item.folder then
							item.label = display(item.path)
						end
					end
				end
			end
		end
		refresh()
		p.refresh = refresh
		p.select = function(item)
			if item.folder then
				listing(item.path, rel(item.path))
			else
				open(item)
			end
		end
		ui.push(p)
	end
	search = function()
		edit.start(ui, {
			title = "搜尋 · 檔名與全文",
			auto = true,
			search = true,
			accept = function(lines)
				local query = vim.trim(table.concat(lines, " "))
				assert(query ~= "", "請輸入關鍵字")
				local p =
					{ title = "搜尋中", rows = {}, empty = "搜尋中 · BS 取消", pending = true, select = open }
				ui.push(p)
				local function active()
					return api.nvim_win_is_valid(win) and top() == p
				end
				store.search(root, query, active, function(rows, skipped)
					if not active() then
						return
					end
					p.rows = rows
					p.pending = nil
					p.title = query
						.. " · "
						.. #rows
						.. (#rows >= 300 and "+" or "")
						.. " 筆"
						.. (skipped > 0 and " · 略過 " .. skipped or "")
					p.empty = "查無結果 · BS 修改關鍵字"
					api.nvim_win_call(win, ui.render)
				end)
			end,
		})
	end
	home = function()
		remember()
		persist(root, s)
		stack = {}
		local rows = {}
		local function add(label, action)
			table.insert(rows, { label = label, action = action })
		end
		add("快速記錄", function()
			ui.capture()
		end)
		add("搜尋筆記", search)
		add("繼續閱讀", function()
			if s.recent[1] then
				open({ path = s.recent[1] })
			else
				listing(root, "筆記目錄")
			end
		end)
		add("最近閱讀", function()
			listing(nil, "最近閱讀", s.recent)
		end)
		add("釘選筆記", function()
			listing(nil, "釘選筆記", s.pins)
		end)
		add("收件匣", function()
			listing(vim.fs.joinpath(root, "inbox"), "收件匣")
		end)
		add("瀏覽資料夾", function()
			listing(root, "筆記目錄")
		end)
		ui.push({
			title = "筆記首頁",
			home = true,
			rows = rows,
			hint = "Enter 開啟  Tab 搜尋  → 目錄  Esc 離開",
			select = function(item)
				item.action()
			end,
		})
	end
	local function dispatch(k)
		local p = top()
		if p.key then
			return p.key(k)
		end
		local i = fn.line(".")
		local item = p.rows[i]
		if p.outline and k == "Tab" then
			return ui.pop()
		end
		if p.pending and (k == "Space" or k == "Tab") then
			return
		end
		if k == "BS" or (p.menu and k == "Esc") then
			ui.pop()
		elseif k == "Esc" then
			if #stack == 1 then
				close()
			else
				home()
			end
		elseif k == "CR" and item then
			p.select(item, i)
		elseif k == "Space" and not p.menu then
			if p.dir and not (item and not item.folder) then
				ui.menu("新增", { "在這裡新增筆記", "快速記錄到收件匣" }, function(n)
					if n == 1 then
						ui.capture(nil, p.dir)
					else
						ui.capture()
					end
				end)
			elseif item and item.path and not item.folder then
				local labels = { "釘選／取消釘選", "快速記錄" }
				if p.dir then
					table.insert(labels, "在這裡新增筆記")
				end
				ui.menu("筆記操作", labels, function(n)
					if n == 1 then
						pin(item.path)
						if p.refresh then
							p.refresh()
							ui.render()
						end
					else
						ui.capture(nil, n == 3 and p.dir or nil)
					end
				end)
			else
				ui.capture()
			end
		elseif k == "Tab" and not p.menu then
			search()
		elseif k == "Right" and #stack == 1 then
			listing(root, "筆記目錄")
		elseif k == "Tab" then
			ui.motion("Down")
		elseif k ~= "Space" and k ~= "CR" then
			ui.motion(k)
		end
	end
	for _, k in ipairs({ "Up", "Down", "Left", "Right", "Tab", "Space", "BS", "Esc", "CR" }) do
		vim.keymap.set("n", "<" .. k .. ">", function()
			local ok, err = pcall(dispatch, k)
			if not ok then
				vim.notify(tostring(err), vim.log.levels.WARN)
			end
		end, { buffer = buf, nowait = true, silent = true })
	end
	-- Some terminals encode Backspace as Ctrl-H, globally mapped to Left.
	vim.keymap.set("i", "<C-h>", "<BS>", { buffer = buf, nowait = true })
	vim.keymap.set("n", "<C-h>", function()
		dispatch("BS")
	end, { buffer = buf, nowait = true })
	vim.keymap.set("i", "<Esc>", "<Esc>", { buffer = buf, nowait = true })
	vim.keymap.set("i", "<CR>", function()
		return top().enterInput()
	end, { expr = true, buffer = buf })
	api.nvim_create_autocmd("InsertLeave", {
		buffer = buf,
		callback = function()
			if top().typing then
				top().leave()
			end
		end,
	})
	api.nvim_create_autocmd("VimResized", {
		buffer = buf,
		callback = function()
			if api.nvim_win_is_valid(win) then
				api.nvim_win_set_config(win, geometry())
			end
		end,
	})
	home()
end
return M
