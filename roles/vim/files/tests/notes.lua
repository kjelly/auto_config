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
	fn.writefile({ "hidden" }, root .. "/.hidden.md")
	fn.writefile({ "text" }, root .. "/skip.txt")
	require("config.gamepad").setup()
	local origin = api.nvim_get_current_win()
	local space = fn.maparg("  ", "n")
	local native = fn.maparg("l", "n")
	press("<Space><Space>l")
	at("快速記錄")
	press("l")
	at("主 題")
	press("<CR>jj")
	at("網路風暴處理")
	press("k")
	assert(fn.line(".") == 2)
	press("j<CR><Tab>llh")
	assert(fn.col(".") == #"網" + 1)
	press("<BS><BS>kk<Esc><CR>hjkl<Esc>")
	at("hjkl")
	press("<BS>jj<CR><Esc>")
	assert(api.nvim_get_current_win() == origin and fn.maparg("l", "n") == native)

	print("PASS hjkl menu, reading, correction and literal insert text")
	press("<Space><Space>")
	press("<Right>")
	at("快速記錄")
	press("<Right>")
	assert(fn.line("$") == 1)
	press("<CR>")
	at("# 標題")
	press("<Tab>")
	assert(fn.line("$") == 2)
	press("<Down><CR>")
	at("## 結論")
	press("<BS>")
	at("主 題")
	press("<CR>")
	at("## 結論")
	press("<Esc>")
	at("快速記錄")
	print("PASS home, folder, fenced outline and resume")
	press("<Tab>")
	assert(picker.mode == "live_grep" and picker.opts.cwd == root)
	choose("enter", "網路", { path = path, line = 3 })
	at("網路風暴處理")
	press("<CR><Tab><Right><Right><Space><Right><CR>封包<Esc>")
	at("網路封包處理")
	assert(fn.readfile(path)[3] == "網路風暴處理")
	press("<CR>")
	at("網路封包處理")
	assert(fn.readfile(path)[3] == "網路封包處理", vim.inspect(warnings))
	press("<BS>")
	assert(picker.mode == "live_grep" and picker.opts.search == "網路")
	choose("tab", "網路")
	assert(picker.mode == "files" and picker.opts.query == "網路")
	choose("tab", "")
	assert(picker.mode == "live_grep")
	at("快速記錄")
	print("PASS search, jump, Chinese replacement, explicit save and back")
	press("<CR>語音草稿<CR>第二行<Esc>")
	at("第二行")
	press("<BS>")
	at("繼續編輯")
	press("<CR>")
	at("第二行")
	press("<CR>")
	local files = fn.glob(root .. "/inbox/*.md", false, true)
	assert(#files == 1, vim.inspect(warnings))
	assert(vim.deep_equal(fn.readfile(files[1]), { "語音草稿", "第二行" }))
	print("PASS capture, multiline input and discard guard")
	press("<Right><Down><CR>")
	at("網路封包處理")
	press("<Space><CR>新段落<Esc><CR>")
	at("新段落")
	assert(fn.readfile(path)[5] == "新段落")
	press("<CR><Tab><Space><Right><CR>更新<Esc>")
	at("更新落")
	fn.writefile({ "外部修改" }, path)
	press("<CR>")
	at("繼續編輯")
	assert(fn.readfile(path)[1] == "外部修改")
	press("<Down><CR>")
	assert(#fn.glob(root .. "/inbox/*.md", false, true) == 2)
	assert(#warnings == 1 and warnings[1]:find("原檔已變更"), vim.inspect(warnings))
	press("<Esc><Esc>")
	assert(api.nvim_get_current_win() == origin and fn.maparg("  ", "n") == space)
	assert(vim.g.mapleader == "," and vim.g.maplocalleader == " " and fn.maparg("<Down>", "n") == "")
	print("PASS append, stale file detection, save copy and original maps")
	vim.o.columns = 38
	vim.o.lines = 15
	fn.writefile({ "甲乙丙", "", "丁戊己" }, path)
	vim.cmd("NotesBrowse")
	press("<Right><Down><CR>")
	press("<Left>")
	press("<Space><Down><Down><CR>")
	press("<Down><Down><Right><Tab><Down><CR>")
	assert(fn.getreg('"') == "甲乙丙\n\n丁戊", fn.getreg('"'))
	press("<BS><BS>")
	press("<Left>")
	press("<CR><Tab><Right><Right><Space><Left><CR>字<Esc>")
	at("甲字")
	press("<Space><Down><CR>")
	at("甲乙丙")
	press("<Tab><Space><CR><Esc>")
	at("甲乙丙")
	press("<BS>")
	press("<Esc><Esc>")
	print("PASS narrow viewport, multi-paragraph copy, reverse selection, undo and empty correction")
	local store = require("config.notes_store")
	fn.writefile({ "A\r", "B" }, path, "b")
	store.save(store.read(path), { "C", "D" })
	assert(vim.deep_equal(fn.readfile(path, "b"), { "C\r", "D" }))
	local first = store.create(root, { "one" })
	local second = store.create(root, { "two" })
	assert(first ~= second and fn.readfile(first)[1] == "one")
	local original = api.nvim_get_current_buf()
	vim.cmd.edit({ args = { path }, magic = { file = false } })
	api.nvim_set_current_line("尚未儲存")
	local doc = store.read(path)
	assert(doc.busy and doc.lines[1] == "尚未儲存")
	assert(not pcall(store.save, doc, { "overwrite" }))
	assert(vim.bo.modified and fn.readfile(path)[1] == "C")
	api.nvim_set_current_buf(original)
	print("PASS CRLF, no final newline, unique names and dirty buffer protection")
	vim.cmd("NotesBrowse")
	press("<Right><Space><CR>同層新建<C-h>增<Esc><CR>")
	local created = fn.glob(root .. "/*.md", false, true)
	assert(#created == 2, vim.inspect(created))
	local new = created[1] == path and created[2] or created[1]
	assert(fn.readfile(new)[1] == "同層新增")
	press("<Esc><Tab>")
	choose("tab", "尚未")
	choose("tab", "尚未")
	assert(picker.mode == "lines" and picker.opts.query == "尚未")
	assert(vim.deep_equal(picker.opts.buffers, { fn.bufnr(path) }))
	choose("enter", "尚未", { bufname = path, line = 1 })
	at("尚未儲存")
	press("<Esc><Esc>")
	assert(#warnings == 1, vim.inspect(warnings))
	print("PASS folder capture, Ctrl-H, fzf handoff for unsaved content")
end
local ok, err = xpcall(test, debug.traceback)
fn.delete(root, "rf")
assert(ok, err)
