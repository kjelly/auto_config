-- Isolated menu integration checks: real keymaps, selection and terminal buffers.
local api = vim.api
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
vim.opt.rtp:prepend(root)
vim.g.mapleader = ","
vim.g.maplocalleader = " "
vim.o.swapfile = false
vim.o.shadafile = "NONE"
local copied = {}
vim.g.clipboard = {
	name = "gamepad-test",
	copy = {
		["+"] = function(text, kind)
			copied = { text = text, kind = kind }
		end,
		["*"] = function() end,
	},
	paste = {
		["+"] = function()
			return { copied.text or {}, copied.kind or "v" }
		end,
		["*"] = function()
			return { {}, "v" }
		end,
	},
}
local notifications = {}
vim.notify = function(message)
	notifications[#notifications + 1] = message
end
vim.keymap.set("n", "<Space>h", "<C-w>h")
vim.keymap.set("x", "<CR>", '"+y')
local original_window_mapping = vim.fn.maparg(" h", "n")
require("config.gamepad").setup()
local checks = {}
local function check(name, fn)
	local ok, err = xpcall(fn, debug.traceback)
	checks[#checks + 1] = { name = name, ok = ok, err = err }
	-- Recover UI state after a failed assertion so later checks stay independent.
	vim.cmd.normal({ args = { vim.keycode("<Esc>") }, bang = true })
	for _, win in ipairs(api.nvim_list_wins()) do
		if api.nvim_win_get_config(win).relative ~= "" then
			pcall(api.nvim_win_close, win, true)
		end
	end
	vim.wait(20, function()
		return false
	end, 1)
end
local function press(keys)
	api.nvim_feedkeys(vim.keycode(keys), "xt", false)
	vim.wait(20, function()
		return false
	end, 1)
end
local function open()
	press("<Space><Space>")
	assert(vim.bo.filetype == "gamepad-menu", "menu did not open")
end
local function select_item(label)
	local rows = api.nvim_buf_get_lines(0, 0, -1, false)
	local target
	for i, row in ipairs(rows) do
		if vim.trim(row) == label then
			target = i
		end
	end
	assert(target, "missing menu item: " .. label)
	for _ = 2, target do
		press("<Down>")
	end
	press("<CR>")
end
local function scratch(lines)
	vim.cmd("enew!")
	api.nvim_buf_set_lines(0, 0, -1, false, lines or { "alpha 世界 omega", "second line", "third line" })
	api.nvim_win_set_cursor(0, { 1, 0 })
end
scratch()
check("default action inserts before the original Unicode character", function()
	scratch({ "甲丙" })
	api.nvim_win_set_cursor(0, { 1, #"甲" })
	open()
	assert(vim.trim(api.nvim_get_current_line()) == "在游標前輸入 (i)")
	press("<CR>")
	press("乙<Esc>")
	assert(api.nvim_get_current_line() == "甲乙丙", api.nvim_get_current_line())
	assert(vim.fn.mode() == "n")
	scratch()
end)
check("menu opens without a word under the cursor", function()
	scratch({ "" })
	open()
	select_item("複製目前單字")
	assert(vim.bo.filetype ~= "gamepad-menu")
	scratch()
end)
check("menu navigation, Esc and Backspace preserve the origin", function()
	local win, buf, cursor = api.nvim_get_current_win(), api.nvim_get_current_buf(), api.nvim_win_get_cursor(0)
	open()
	assert(api.nvim_win_get_cursor(0)[1] == 1)
	press("<Down><Tab>")
	assert(api.nvim_win_get_cursor(0)[1] == 3)
	press("<Up>")
	assert(api.nvim_win_get_cursor(0)[1] == 2)
	press("<Esc>")
	assert(api.nvim_get_current_win() == win and api.nvim_get_current_buf() == buf)
	assert(vim.deep_equal(api.nvim_win_get_cursor(0), cursor))
	open()
	press("<BS>")
	assert(api.nvim_get_current_win() == win)
	assert(vim.fn.maparg(" h", "n") == original_window_mapping, "existing localleader mapping changed")
end)
check("h and Left dismiss the menu without changing native mappings", function()
	local origin = api.nvim_get_current_win()
	for _, key in ipairs({ "h", "<Left>" }) do
		local before = vim.fn.maparg(key, "n")
		open()
		press("j")
		assert(api.nvim_win_get_cursor(0)[1] == 2)
		press("k")
		assert(api.nvim_win_get_cursor(0)[1] == 1)
		press(key)
		assert(api.nvim_get_current_win() == origin and vim.fn.maparg(key, "n") == before)
	end
end)
check("copy line and word to the clipboard", function()
	open()
	select_item("複製目前行")
	assert(copied.text[1] == "alpha 世界 omega" and copied.kind == "V")
	open()
	select_item("複製目前單字")
	assert(copied.text[1] == "alpha" and copied.kind == "v")
end)
check("start selection and copy with the existing Enter mapping", function()
	open()
	press("<Down>")
	assert(vim.trim(api.nvim_get_current_line()) == "開始選取文字 (v)")
	press("<CR>")
	assert(vim.fn.mode() == "v", "selection did not start")
	press("<Right><Right><CR>")
	assert(copied.text[1] == "alp", vim.inspect(copied))
	assert(vim.fn.mode() == "n")
end)
check("visual menu cancellation restores Unicode selection", function()
	api.nvim_win_set_cursor(0, { 1, 6 })
	vim.cmd.normal({ args = { "v" }, bang = true })
	press("<Right>")
	local anchor, cursor = vim.fn.getpos("v"), api.nvim_win_get_cursor(0)
	open()
	press("<Esc>")
	assert(vim.fn.mode() == "v", "visual selection was lost on cancellation")
	assert(vim.deep_equal(vim.fn.getpos("v"), anchor))
	assert(vim.deep_equal(api.nvim_win_get_cursor(0), cursor))
	open()
	select_item("複製選取文字")
	assert(copied.text[1] == "世界", vim.inspect(copied))
end)
check("linewise menu selection preserves register type", function()
	api.nvim_win_set_cursor(0, { 1, 0 })
	open()
	select_item("開始整行選取")
	assert(vim.fn.mode() == "V")
	press("<Down>")
	open()
	select_item("複製選取文字")
	assert(
		copied.kind == "V" and table.concat(copied.text, "\n") == "alpha 世界 omega\nsecond line\n",
		vim.inspect(copied)
	)
end)
check("undo, redo and jumps act on the source buffer", function()
	scratch({ "one" })
	vim.bo.undolevels = vim.bo.undolevels -- Close the undo block of the setup.
	api.nvim_buf_set_lines(0, 0, -1, false, { "two" })
	open()
	select_item("復原、重做與關閉 …")
	assert(vim.bo.filetype == "gamepad-menu", "submenu did not open")
	select_item("復原")
	assert(api.nvim_get_current_line() == "one", api.nvim_get_current_line())
	open()
	select_item("復原、重做與關閉 …")
	select_item("重做")
	assert(api.nvim_get_current_line() == "two", api.nvim_get_current_line())
	scratch({ "first", "second", "third" })
	vim.cmd.normal({ args = { "G" }, bang = true })
	assert(api.nvim_win_get_cursor(0)[1] == 3)
	open()
	select_item("開檔與跳轉 …")
	select_item("回到上一個位置")
	assert(api.nvim_win_get_cursor(0)[1] == 1, vim.inspect(api.nvim_win_get_cursor(0)))
	open()
	select_item("開檔與跳轉 …")
	select_item("前往下一個位置")
	assert(api.nvim_win_get_cursor(0)[1] == 3, vim.inspect(api.nvim_win_get_cursor(0)))
end)
check("pickers use the config wrapper and report a missing picker", function()
	scratch()
	local called = 0
	_G.FzfBuffer = function()
		called = called + 1
	end
	open()
	select_item("開檔與跳轉 …")
	select_item("切換 Buffer")
	_G.FzfBuffer = nil
	assert(called == 1, "wrapper was not called")
	notifications = {}
	open()
	select_item("開檔與跳轉 …")
	select_item("搜尋文字")
	assert(#notifications == 1 and notifications[1]:find("手把選單", 1, true), vim.inspect(notifications))
	assert(vim.bo.filetype ~= "gamepad-menu")
end)
check("close leaves the other window open", function()
	scratch()
	local keep = api.nvim_get_current_win()
	vim.cmd("split")
	open()
	select_item("復原、重做與關閉 …")
	select_item("關閉視窗")
	assert(#api.nvim_tabpage_list_wins(0) == 1 and api.nvim_get_current_win() == keep)
end)
check("save acts on the source file", function()
	local path = vim.fn.tempname()
	scratch({ "saved using gamepad" })
	api.nvim_buf_set_name(0, path)
	open()
	select_item("儲存檔案")
	assert(vim.fn.readfile(path)[1] == "saved using gamepad")
	assert(not vim.bo.modified)
	api.nvim_buf_delete(0, {})
	vim.fn.delete(path)
end)
check("select raw terminals and switch back without closing them", function()
	scratch()
	local editor_win, editor_buf = api.nvim_get_current_win(), api.nvim_get_current_buf()
	-- Opening and cancelling records the editor before creating terminal windows.
	open()
	press("<Esc>")
	vim.cmd("split")
	vim.cmd("enew!")
	local job = vim.fn.jobstart({ "sh" }, { term = true })
	assert(job > 0)
	local terminal_win, terminal_buf = api.nvim_get_current_win(), api.nvim_get_current_buf()
	api.nvim_set_current_win(editor_win)
	open()
	select_item("選擇 Terminal")
	assert(vim.bo.filetype == "gamepad-menu", "terminal selector did not open")
	press("<CR>")
	assert(api.nvim_get_current_buf() == terminal_buf)
	assert(vim.fn.mode() == "n")
	open()
	select_item("切換編輯區 / Terminal")
	assert(api.nvim_get_current_win() == editor_win and api.nvim_get_current_buf() == editor_buf)
	assert(api.nvim_win_is_valid(terminal_win) and api.nvim_buf_is_valid(terminal_buf))
	open()
	select_item("切換編輯區 / Terminal")
	assert(api.nvim_get_current_win() == terminal_win)
	assert(vim.fn.maparg("  ", "t") == "", "terminal spaces must reach the shell")
	vim.fn.jobstop(job)
	api.nvim_set_current_win(editor_win)
	api.nvim_win_close(terminal_win, true)
	api.nvim_buf_delete(terminal_buf, { force = true })
end)
check("Alt+D uses the original terminal mapping from the source window", function()
	vim.cmd.source(root .. "/lua/config/keymaps.vim")
	scratch()
	vim.bo.filetype = "terminal"
	local origin = api.nvim_get_current_buf()
	local offset
	local previous = _G.FloatermNext
	_G.FloatermNext = function(delta)
		assert(api.nvim_get_current_buf() == origin)
		offset = delta
	end
	press("<Space><Space><Up><CR>")
	_G.FloatermNext = previous
	assert(offset == -1, "expected the previous terminal")
end)
local failed = 0
for _, result in ipairs(checks) do
	io.stdout:write((result.ok and "PASS " or "FAIL ") .. result.name .. "\n")
	if not result.ok then
		failed = failed + 1
		io.stdout:write(result.err .. "\n")
	end
end
io.stdout:flush()
vim.cmd(failed == 0 and "noautocmd qa!" or "noautocmd cquit")
