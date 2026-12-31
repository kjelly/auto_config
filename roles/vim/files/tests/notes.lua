-- nvim --clean --headless -l roles/vim/files/tests/notes.lua
local api, fn = vim.api, vim.fn
vim.opt.rtp:prepend(fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h"))
vim.o.shadafile = "NONE"
vim.o.swapfile = false
vim.g.mapleader = ","
vim.g.maplocalleader = " "
vim.g.notes_persist = false
vim.cmd.source(vim.api.nvim_get_runtime_file("lua/config/keymaps.vim", false)[1])
local root = fn.tempname()
vim.g.notes_root = root
local path = root .. "/主 題.md"
local warnings = {}
vim.notify = function(msg, level)
	if level then
		table.insert(warnings, msg)
	end
end
local function press(keys)
	api.nvim_feedkeys(vim.keycode(keys), "xt", false)
	vim.wait(35, function()
		return false
	end, 2)
	assert(vim.v.errmsg == "", vim.v.errmsg)
end
local function at(text)
	assert(
		api.nvim_get_current_line():find(text, 1, true),
		text .. " missing: " .. vim.inspect(api.nvim_buf_get_lines(0, 0, -1, false)) .. " " .. vim.inspect(warnings)
	)
end
-- Isolate the controller contract from the external picker and its terminal.
local picker
local function stub(mode)
	return function(opts)
		picker = { mode = mode, opts = opts }
	end
end
package.loaded["fzf-lua"] = { live_grep = stub("live_grep"), files = stub("files"), lines = stub("lines") }
package.loaded["fzf-lua.path"] = {
	entry_to_file = function(entry)
		return entry
	end,
}
package.loaded["fzf-lua"].fzf_exec = function(labels, opts)
	picker = { labels = labels, opts = opts, mode = "list" }
end
local executable = fn.executable
fn.executable = function(cmd)
	if cmd == "rg" or cmd == "fzf" then
		return 1
	end
	return executable(cmd)
end
local function choose(key, query, entry)
	picker.opts.last_query = query
	picker.opts.actions[key]({ entry }, picker.opts)
	vim.wait(30, function()
		return false
	end, 1)
end
local function test()
	fn.mkdir(root, "p", 448)
	fn.writefile({ "# 標題", "", "網路風暴處理", "", "```", "# 假標題", "```", "## 結論", "結尾" }, path)
	require("config.gamepad").setup()
	local win = api.nvim_get_current_win()
	local tab = api.nvim_get_current_tabpage()
	local function same()
		assert(api.nvim_get_current_win() == win and api.nvim_get_current_tabpage() == tab)
		assert(#api.nvim_list_tabpages() == 1 and #api.nvim_list_wins() == 1)
		assert(api.nvim_win_get_config(win).relative == "")
	end
	local function home()
		same()
		assert(vim.bo.filetype == "notes-home", vim.bo.filetype)
	end
	local function file(name)
		same()
		assert(
			api.nvim_buf_get_name(0) == name and vim.bo.buftype == "" and vim.bo.filetype == "markdown",
			vim.inspect({ api.nvim_buf_get_name(0), vim.bo.buftype, vim.bo.filetype })
		)
	end
	local function menu(label)
		assert(vim.bo.filetype == "gamepad-menu", vim.bo.filetype)
		for i, v in ipairs(api.nvim_buf_get_lines(0, 0, -1, false)) do
			if vim.trim(v) == label then
				press(("<Down>"):rep(i - 1) .. "<CR>")
				return
			end
		end
		error(label)
	end
	local dev = api.nvim_get_current_buf()
	api.nvim_set_current_line("未儲存開發內容")
	vim.o.hidden = false
	press("<Space><Space>l")
	home()
	assert(fn.maparg(" ", "n", false, true).nowait == 0, "home must wait for the second Space")
	press("<Space><Space>")
	assert(vim.bo.filetype == "gamepad-menu")
	press("<BS>")
	home()
	press("l")
	assert(picker.mode == "files")
	choose("enter", "主", { path = path, line = 0 })
	file(path)
	local note = api.nvim_get_current_buf()
	assert(fn.maparg("  ", "n", false, true).buffer == 1)
	assert(fn.maparg(" ", "n", false, true).nowait == 0)
	press("<Space>")
	at("儲存")
	-- A late second press must still open the gamepad menu.
	press("<Space>")
	at("在游標前輸入")
	press("<Down>")
	at("開始選取文字")
	press("<Space>")
	at("儲存")
	press("<BS>")
	file(path)
	press("<Space><Space>")
	at("在游標前輸入")
	press("<Esc>")
	file(path)
	print("PASS home and note Space prefixes, delayed menu switching and cancellation")
	local other_path = root .. "/另一篇.md"
	fn.writefile({ "其他內容" }, other_path)
	press("<Space><Right>")
	assert(picker.mode == "files")
	file(path)
	choose("enter", "其他", { path = other_path, line = 0 })
	file(other_path)
	press("A未存<Esc>")
	press("<Space>")
	menu("搜尋筆記全文")
	assert(picker.mode == "live_grep")
	local dirty = api.nvim_get_current_buf()
	choose("enter", "主", { path = path, line = 1 })
	file(path)
	assert(vim.bo[dirty].modified and fn.readfile(other_path)[1] == "其他內容")
	press("<Space>")
	press("l")
	assert(picker.mode == "files")
	choose("enter", "另", { path = other_path, line = 0 })
	at("其他內容未存")
	press("u")
	press("<Space>")
	menu("瀏覽其他筆記 (→ / l)")
	choose("enter", "主", { path = path, line = 1 })
	file(path)
	print("PASS switch between notes from both pickers without writing a dirty buffer")
	assert(vim.bo[dev].modified)
	assert(fn.maparg("l", "n", false, true).buffer == 1)
	press("<Tab>")
	assert(picker.mode == "list" and #picker.labels == 2, vim.inspect(picker))
	choose("enter", "", picker.labels[2])
	at("## 結論")
	press("<BS>")
	home()
	assert(picker.mode == "files" and picker.opts.query == "主")
	press("<Tab>")
	assert(picker.mode == "live_grep")
	choose("enter", "網路", { path = path, line = 3 })
	file(path)
	at("網路風暴處理")
	print("PASS same-window home, Markdown, fzf file, heading and search callbacks")
	press("<CR>測試<Esc>")
	at("測試網路")
	assert(vim.bo.modified and fn.readfile(path)[3] == "網路風暴處理")
	press("u")
	at("網路風暴")
	press("<C-r>")
	at("測試網路")
	press("u")
	press("0vll<Esc>")
	press("vl<Space>")
	menu("取代 (c)")
	press("封包<Esc>")
	at("網路封包處理")
	local writes = 0
	api.nvim_create_autocmd("BufWritePost", {
		buffer = note,
		callback = function()
			writes = writes + 1
		end,
	})
	press("<Space>")
	menu("儲存")
	assert(writes == 1 and fn.readfile(path)[3] == "網路封包處理")
	print("PASS native insert, undo, redo, visual change and BufWritePost")
	press("<Space><Space>")
	menu("在游標前輸入 (i)")
	press("改<Esc>")
	assert(vim.bo.modified)
	press("<BS>")
	menu("繼續編輯")
	file(path)
	press("<BS>")
	menu("保留在 Buffer 並返回")
	home()
	assert(vim.bo[note].modified and picker.opts.search == "網路")
	choose("tab", "")
	choose("tab", "")
	assert(picker.mode == "lines" and vim.deep_equal(picker.opts.buffers, { note }))
	choose("enter", "改", { bufname = path, line = 3 })
	assert(api.nvim_get_current_buf() == note and vim.bo.modified)
	print("PASS original Space Space, dirty buffer and search resume")
	press("<Esc>")
	file(path)
	assert(api.nvim_get_current_buf() == note and vim.bo.modified)
	assert(fn.maparg("l", "n") == "", vim.inspect(fn.maparg("l", "n", false, true)))
	assert(api.nvim_buf_get_lines(dev, 0, 1, false)[1] == "未儲存開發內容")
	vim.keymap.set("n", "l", "<Nop>", { buffer = note })
	vim.cmd("NotesBrowse")
	press("jj<CR>")
	file(path)
	vim.cmd("NotesKeys")
	assert(fn.maparg("l", "n") == "<Nop>")
	vim.cmd("NotesKeys")
	assert(fn.maparg("l", "n") ~= "<Nop>")
	press("<Esc>")
	assert(fn.maparg("l", "n") == "<Nop>" and vim.g.mapleader == "," and vim.g.maplocalleader == " ")
	print("PASS exit stays on modified note and restores only native keymaps")
	vim.cmd("NotesBrowse")
	press("<CR>語音hjkl<CR>第二行<Esc>")
	local new = api.nvim_buf_get_name(0)
	file(new)
	assert(fn.filereadable(new) == 0 and vim.bo.modified)
	press("<CR>")
	home()
	assert(vim.deep_equal(fn.readfile(new), { "語音hjkl", "第二行" }))
	press("jj<CR>")
	file(new)
	press("<Space>")
	menu("釘選／取消釘選")
	press("<BS>")
	home()
	press("jjjj<CR>")
	assert(#picker.labels == 1)
	choose("enter", "", picker.labels[1])
	file(new)
	-- A second window displaying the same buffer must use its own native maps.
	vim.cmd("vsplit")
	local other = api.nvim_get_current_win()
	assert(other ~= win and fn.maparg("l", "n") == "")
	api.nvim_set_current_win(win)
	assert(fn.maparg("l", "n", false, true).buffer == 1)
	api.nvim_win_close(other, false)
	press("<Esc>")
	file(new)
	assert(fn.maparg("l", "n") == "")
	print("PASS shared buffer keymap scope")
	vim.cmd("NotesBrowse")
	press("<CR>未存草稿<Esc><Esc>")
	local draft = api.nvim_get_current_buf()
	assert(vim.bo.modified)
	vim.cmd("NotesBrowse")
	press("G<CR>")
	for _, label in ipairs(picker.labels) do
		if label:find(fn.fnamemodify(api.nvim_buf_get_name(draft), ":t"), 1, true) then
			choose("enter", "", label)
			break
		end
	end
	assert(api.nvim_get_current_buf() == draft and vim.bo.modified)
	press("<Esc>")
	assert(api.nvim_get_current_buf() == draft)
	vim.cmd("NotesBrowse")
	press("<Esc>")
	same()
	assert(vim.bo.buftype == "" and api.nvim_get_current_buf() ~= dev and vim.bo[draft].modified)
	print("PASS reopen drafts and leave home without restoring a prior workspace")
	-- A plain :buffer or :Note does not go through the browser's open callback.
	vim.cmd.buffer(note)
	local before = api.nvim_win_get_cursor(0)
	press("<Space><Space>")
	press("<Space>")
	at("儲存")
	press("<BS>")
	file(path)
	assert(api.nvim_get_current_buf() == note and vim.bo.modified)
	assert(vim.deep_equal(before, api.nvim_win_get_cursor(0)))
	press("<Esc>")
	vim.cmd("NotesMenu")
	at("儲存")
	press("<Esc>")
	press("<Esc>")
	assert(fn.maparg("l", "n") == "<Nop>")
	assert(fn.maparg("  ", "n", false, true).buffer == 0)
	print("PASS direct file menu, re-entry after Esc and original local mappings")
	assert(#warnings == 0, vim.inspect(warnings))
	print("PASS native quick capture, UTF-8, recent and pinned")
end
local ok, err = xpcall(test, debug.traceback)
fn.delete(root, "rf")
assert(ok, err)
