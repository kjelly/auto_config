local M = {}
local api = vim.api
local active_menu
local last_editor
local visual_modes = { v = true, V = true, ["\022"] = true }

local function context()
	local mode = vim.fn.mode()
	local has_word, word = pcall(vim.fn.expand, "<cword>")
	local ctx = {
		win = api.nvim_get_current_win(),
		buf = api.nvim_get_current_buf(),
		cursor = api.nvim_win_get_cursor(0),
		view = vim.fn.winsaveview(),
		tick = api.nvim_buf_get_changedtick(0),
		word = has_word and word or "",
		line = api.nvim_get_current_line(),
	}
	if visual_modes[mode] then
		ctx.mode = mode
		ctx.anchor = vim.fn.getpos("v")
		ctx.text = vim.fn.getregion(ctx.anchor, vim.fn.getpos("."), { type = mode })
		vim.cmd.normal({ args = { vim.keycode("<Esc>") }, bang = true })
	end
	if vim.bo[ctx.buf].buftype == "" then
		last_editor = { win = ctx.win, buf = ctx.buf }
	end
	return ctx
end

local function restore(ctx, selection)
	if
		not api.nvim_win_is_valid(ctx.win)
		or not api.nvim_buf_is_valid(ctx.buf)
		or api.nvim_win_get_buf(ctx.win) ~= ctx.buf
	then
		return false
	end
	api.nvim_set_current_win(ctx.win)
	vim.fn.winrestview(ctx.view)
	if selection and ctx.mode and api.nvim_buf_get_changedtick(ctx.buf) == ctx.tick then
		api.nvim_win_set_cursor(ctx.win, { ctx.anchor[2], ctx.anchor[3] - 1 })
		vim.cmd.normal({ args = { ctx.mode }, bang = true })
		api.nvim_win_set_cursor(ctx.win, ctx.cursor)
	end
	return true
end

-- A normal-mode float keeps the menu usable with a gamepad without a search prompt.
local function choose(ctx, title, items, shortcut, switch_menu, parent)
	local buf = api.nvim_create_buf(false, true)
	local labels, width = {}, 44
	for i, item in ipairs(items) do
		labels[i] = " " .. item.label .. " "
		width = math.max(width, vim.fn.strdisplaywidth(labels[i]))
	end
	width = math.max(1, math.min(width, vim.o.columns - 4))
	local height = 0
	for _, label in ipairs(labels) do
		height = height + math.ceil(vim.fn.strdisplaywidth(label) / width)
	end
	height = math.max(1, math.min(height, vim.o.lines - 6))
	api.nvim_buf_set_lines(buf, 0, -1, false, labels)
	vim.bo[buf].bufhidden = "wipe"
	vim.bo[buf].modifiable = false
	vim.bo[buf].filetype = "gamepad-menu"
	local win = api.nvim_open_win(buf, true, {
		relative = "editor",
		style = "minimal",
		border = "single",
		width = width,
		height = height,
		row = math.max(0, math.floor((vim.o.lines - height - 2) / 2)),
		col = math.max(0, math.floor((vim.o.columns - width - 2) / 2)),
		title = " " .. title .. " ",
		title_pos = "center",
		footer = width < 36 and " ↑↓ Enter ← "
			or shortcut and " ↑↓選擇  →筆記  Enter執行  ←返回 "
			or " ↑↓ 選擇 · Enter 執行 · ← 返回 ",
		footer_pos = "center",
	})
	active_menu = win
	vim.wo[win].cursorline = true
	vim.wo[win].cursorlineopt = "line"
	vim.wo[win].wrap = true
	vim.wo[win].spell = false
	local closed = false
	local function finish(item, return_focus)
		if closed then
			return
		end
		closed = true
		active_menu = nil
		if api.nvim_win_is_valid(win) then
			api.nvim_win_close(win, true)
		end
		if return_focus == false then
			return
		end
		local function run()
			if not restore(ctx, not item or item.reselect) then
				return
			end
			if item then
				local ok, err = pcall(item.action)
				if not ok then
					vim.notify("手把選單：" .. tostring(err), vim.log.levels.ERROR)
				end
			end
		end
		-- Open the home screen before the next queued controller key is read.
		if item and item.immediate then
			run()
		else
			vim.schedule(run)
		end
	end
	local function move(delta)
		local row = api.nvim_win_get_cursor(win)[1]
		api.nvim_win_set_cursor(win, { (row - 1 + delta) % #items + 1, 0 })
	end
	local function map(keys, callback)
		vim.keymap.set("n", keys, callback, { buffer = buf, silent = true, nowait = true })
	end
	for _, key in ipairs({ "<Down>", "<Tab>", "j" }) do
		map(key, function()
			move(1)
		end)
	end
	for _, key in ipairs({ "<Up>", "<S-Tab>", "k" }) do
		map(key, function()
			move(-1)
		end)
	end
	if switch_menu then
		map("<Space>", function()
			finish({ action = switch_menu })
		end)
	end
	if shortcut then
		local function open_shortcut()
			finish(shortcut)
		end
		map("<Right>", open_shortcut)
		map("l", open_shortcut)
	end
	map("<CR>", function()
		finish(items[api.nvim_win_get_cursor(win)[1]])
	end)
	map("<LeftMouse>", function()
		local pos = vim.fn.getmousepos()
		if pos.winid == win and items[pos.line] then
			finish(items[pos.line])
		end
	end)
	for _, key in ipairs({ "<BS>", "<Left>", "h", "<RightMouse>" }) do
		map(key, function()
			finish(parent and { action = parent })
		end)
	end
	for _, key in ipairs({ "<Esc>", "q" }) do
		map(key, function()
			finish()
		end)
	end
	for _, item in ipairs(items) do
		if item.key then
			map(item.key, function()
				finish(item)
			end)
		end
	end
	api.nvim_create_autocmd("WinLeave", {
		buffer = buf,
		once = true,
		callback = function()
			vim.schedule(function()
				finish(nil, false)
			end)
		end,
	})
	api.nvim_create_autocmd("WinClosed", {
		pattern = tostring(win),
		once = true,
		callback = function()
			vim.schedule(function()
				finish(nil, false)
			end)
		end,
	})
end

-- Allow other controller surfaces to reuse the same transient menu.
function M.choose(title, items, switch_menu, shortcut, parent)
	choose(context(), title, items, shortcut, switch_menu, parent)
end

local function copy(text, kind, label)
	vim.fn.setreg('"', text, kind)
	vim.fn.setreg("+", text, kind)
	vim.notify("已複製" .. label)
end

local function terminals()
	return vim.tbl_filter(function(buf)
		return vim.bo[buf].buftype == "terminal"
	end, api.nvim_list_bufs())
end

local function show_terminal(buf)
	if not buf then
		require("config.terminal").NewTerminal()
		vim.cmd.stopinsert()
		return api.nvim_get_current_buf()
	end
	for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
		if api.nvim_win_get_buf(win) == buf then
			api.nvim_set_current_win(win)
			return buf
		end
	end
	local win = require("config.terminal").get_window()
	if win then
		api.nvim_set_current_win(win)
	else
		vim.cmd("leftabove split")
		api.nvim_win_set_height(0, math.max(1, math.floor(vim.o.lines * 0.4)))
	end
	api.nvim_win_set_buf(0, buf)
	return buf
end

local function toggle_terminal(ctx)
	if vim.bo[ctx.buf].buftype ~= "terminal" then
		local _, buf = require("config.terminal").get_window()
		show_terminal(buf or terminals()[1])
		return
	end
	if last_editor and api.nvim_buf_is_valid(last_editor.buf) then
		if api.nvim_win_is_valid(last_editor.win) and api.nvim_win_get_buf(last_editor.win) == last_editor.buf then
			api.nvim_set_current_win(last_editor.win)
		else
			api.nvim_win_set_buf(0, last_editor.buf)
		end
		return
	end
	for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
		if api.nvim_win_get_config(win).relative == "" and vim.bo[api.nvim_win_get_buf(win)].buftype == "" then
			api.nvim_set_current_win(win)
			return
		end
	end
	-- Keep the shell running even when there is no previous editor window.
	api.nvim_win_set_buf(0, api.nvim_create_buf(true, false))
end

-- Prefer the config's own wrappers, which pick the main window first; fall
-- back to the plain picker so the menu also works without them.
local function picker(global, command)
	return function()
		if type(_G[global]) == "function" then
			_G[global]()
		else
			vim.cmd(command)
		end
	end
end

local function jump(keys)
	return function()
		vim.cmd.normal({ args = { vim.keycode(keys) }, bang = true })
	end
end

function M.alt_d_item()
	local terminal = vim.bo.filetype == "terminal"
	return {
		label = terminal and "上一個 Terminal (Alt+D)" or "切回上一個 Buffer (Alt+D)",
		action = function()
			if not terminal and vim.fn.bufnr("#") == -1 then
				return vim.notify("沒有上一個 Buffer")
			end
			if vim.tbl_isempty(vim.fn.maparg("<M-d>", "n", false, true)) then
				return vim.notify("找不到 Alt+D 快捷鍵", vim.log.levels.WARN)
			end
			-- Use the actual expression mapping after restoring the source window.
			vim.cmd.normal({ args = { vim.keycode("<M-d>") } })
		end,
	}
end

local navigation = {
	{ label = "切換 Buffer", action = picker("FzfBuffer", "FzfLua buffers") },
	{ label = "開啟檔案", action = picker("FindFileCwd", "FzfLua files") },
	{ label = "最近開過的檔案", action = picker("", "FzfLua oldfiles") },
	{ label = "搜尋文字", action = picker("", "FzfLua live_grep") },
	{
		label = "跳到定義",
		action = function()
			vim.lsp.buf.definition()
		end,
	},
	{ label = "回到上一個位置", action = jump("<C-o>") },
	-- :normal drops a leading Tab, which is what <C-i> is; the count keeps it.
	{ label = "前往下一個位置", action = jump("1<C-i>") },
}

local editing = {
	{ label = "復原", action = vim.cmd.undo },
	{ label = "重做", action = vim.cmd.redo },
	{
		label = "關閉視窗",
		action = function()
			-- An unsaved last window makes this fail; the menu reports the reason.
			vim.cmd.quit()
		end,
	},
}

function M.open()
	if active_menu and api.nvim_win_is_valid(active_menu) then
		api.nvim_set_current_win(active_menu)
		return
	end
	local ctx = context()
	local items = {}
	local function add(label, action)
		items[#items + 1] = { label = label, action = action }
	end
	if ctx.mode then
		add("複製選取文字", function()
			copy(ctx.text, ctx.mode, "選取文字")
		end)
	elseif vim.bo[ctx.buf].buftype == "" and vim.bo[ctx.buf].modifiable and not vim.bo[ctx.buf].readonly then
		add("在游標前輸入 (i)", function()
			api.nvim_feedkeys("i", "in", false)
		end)
	end
	add("開始選取文字 (v)", jump("v"))
	add("開檔與跳轉 …", function()
		choose(ctx, "開檔與跳轉", navigation)
	end)
	add("復原、重做與關閉 …", function()
		choose(ctx, "復原、重做與關閉", editing)
	end)
	add("編輯工作區筆記 (,esn)", function()
		require("config.notes").open("g", nil, true)
	end)
	add("開始整行選取", function()
		vim.cmd.normal({ args = { "V" }, bang = true })
	end)
	add("複製目前行", function()
		copy({ ctx.line }, "V", "目前行")
	end)
	add("複製目前單字", function()
		if ctx.word ~= "" then
			copy(ctx.word, "v", "目前單字")
		end
	end)
	add("切換編輯區 / Terminal", function()
		toggle_terminal(ctx)
	end)
	add("選擇 Terminal", function()
		local choices = {}
		for _, buf in ipairs(terminals()) do
			local target = buf
			local name = vim.b[buf].floaterm_name or vim.b[buf].term_title or api.nvim_buf_get_name(buf)
			choices[#choices + 1] = {
				label = ("[%d] %s"):format(buf, name:gsub("[\r\n]", " ")),
				action = function()
					show_terminal(target)
				end,
			}
		end
		if #choices == 0 then
			vim.notify("目前沒有 Terminal；可選擇「新增 Terminal」")
		else
			choose(ctx, "選擇 Terminal", choices)
		end
	end)
	add("繼續 Terminal 輸入", function()
		local _, visible = require("config.terminal").get_window()
		local buf = show_terminal(vim.bo[ctx.buf].buftype == "terminal" and ctx.buf or visible or terminals()[1])
		local channel = vim.bo[buf].channel
		if channel > 0 and vim.fn.jobwait({ channel }, 0)[1] == -1 then
			vim.cmd.startinsert()
		else
			vim.notify("這個 Terminal 已結束，請新增 Terminal")
		end
	end)
	add("新增 Terminal", function()
		show_terminal()
	end)
	if vim.bo[ctx.buf].buftype == "" and api.nvim_buf_get_name(ctx.buf) ~= "" then
		add("儲存檔案", function()
			vim.cmd.update()
		end)
	end
	local notes
	if not ctx.mode then
		notes = {
			label = "瀏覽筆記 →",
			immediate = true,
			action = function()
				require("config.notes").open()
			end,
		}
		table.insert(items, notes)
	end
	local switch_menu
	if not ctx.mode and require("config.notes").is_note(ctx.buf) then
		switch_menu = require("config.notes").menu
		table.insert(items, { label = "筆記操作 (Space)", action = switch_menu })
	end
	add(ctx.mode and "追加選取文字到筆記 (,ne)" or "快速追加到筆記 (,ne)", function()
		local notes_api = require("config.notes")
		local lines = ctx.mode and notes_api.excerpt(ctx.text, ctx.anchor[2], ctx.cursor[1]) or nil
		notes_api.open("e", lines, true)
	end)
	if not ctx.mode then
		-- Up wraps from the first item, regardless of the buffer type.
		table.insert(items, M.alt_d_item())
	end
	choose(ctx, "手把選單", items, notes, switch_menu)
end

function M.setup()
	require("config.notes").setup()
	vim.keymap.set({ "n", "x" }, "<Space><Space>", M.open, { silent = true, desc = "手把選單" })
	api.nvim_create_user_command("GamepadMenu", M.open, { desc = "開啟手把選單", force = true })
end

return M
