-- nvim --clean --headless -l roles/vim/files/tests/notes_tools.lua
local api, fn = vim.api, vim.fn
local config = fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
vim.opt.rtp:prepend(config)
vim.cmd("filetype on")
vim.o.shadafile = "NONE"
vim.o.swapfile = false
vim.g.mapleader = ","
local tmp = fn.tempname()
local root = tmp .. "/notes"
vim.g.notes_root = root
vim.g.notes_persist = false
local warnings = {}
vim.notify = function(msg, level)
	if level then
		table.insert(warnings, msg)
	end
end
local function press(keys)
	api.nvim_feedkeys(vim.keycode(keys), "xt", false)
	vim.wait(15, function()
		return false
	end, 1)
	assert(vim.v.errmsg == "", vim.v.errmsg)
end
local function rows()
	return api.nvim_buf_get_lines(0, 0, -1, false)
end
local function select(label)
	for i, line in ipairs(rows()) do
		if line:find(label, 1, true) then
			local delta = i - fn.line(".")
			press((delta < 0 and "<Up>" or "<Down>"):rep(math.abs(delta)))
			vim.cmd.redraw()
			assert(fn.line(".") == i and fn.line("w0") <= i and i <= fn.line("w$"))
			assert(vim.wo.cursorline and api.nvim_win_get_width(0) <= vim.o.columns)
			press("<CR>")
			return
		end
	end
	error(vim.inspect({ label, rows(), warnings }))
end
local function fixture(rel, lines)
	local path = root .. "/" .. rel
	fn.mkdir(vim.fs.dirname(path), "p")
	assert(fn.writefile(lines, path) == 0)
	return path
end
local function edit(path)
	vim.cmd.edit({ args = { path }, mods = { hide = true }, magic = { file = false } })
	return api.nvim_get_current_buf()
end
-- Use an embedded editor so TextChangedI, the popup and mouse hit testing
-- run in a real input loop, including redraws between keystrokes.
local function test_input()
	local dir = tmp .. "/input"
	fn.mkdir(dir .. "/甲", "p")
	fn.writefile({ "# 技術" }, dir .. "/甲/說 明.md")
	local child = fn.jobstart(
		{ vim.v.progpath, "--embed", "--headless", "-n", "-i", "NONE", "-u", "NONE" },
		{ rpc = true }
	)
	local function rpc(method, ...)
		return vim.rpcrequest(child, "nvim_" .. method, ...)
	end
	local function lua(code, ...)
		return rpc("exec_lua", code, { ... })
	end
	local function await(code)
		assert(
			vim.wait(1500, function()
				return lua("return " .. code)
			end, 10),
			code .. ": " .. lua("return vim.v.errmsg")
		)
	end
	local ok, err = xpcall(function()
		rpc("ui_attach", 32, 48, { rgb = true })
		lua(
			[=[
			local root, config = ...
			vim.opt.rtp:prepend(config)
			vim.g.notes_root, vim.g.notes_persist, vim.g.mapleader = root, false, ","
			vim.o.mouse, vim.o.completeopt = "a", "menuone,noselect"
			require("config.gamepad").setup()
			vim.cmd.edit(root .. "/source.md")
		]=],
			dir,
			config
		)
		rpc("input", "i[[")
		await("vim.fn.pumvisible() == 1")
		assert(lua("return vim.fn.complete_info().items[2].menu") == "甲/說 明.md")
		rpc("input", "<Down><Down><CR><Esc>")
		await("vim.fn.mode() == 'n'")
		assert(rpc("get_current_line") == "[[甲/說 明]]", rpc("get_current_line"))
		rpc("input", "o<Esc>,ny")
		await("vim.bo.filetype == 'gamepad-menu'")
		local pos = lua("vim.cmd.redraw() return vim.fn.screenpos(vim.api.nvim_get_current_win(), 2, 1)")
		for _, event in ipairs({ "press", "release" }) do
			rpc("input_mouse", "left", event, "", 0, pos.row - 1, pos.col)
		end
		await("vim.bo.filetype ~= 'gamepad-menu'")
		assert(rpc("get_current_line") == "[[甲/說 明]]")
		-- Blank space and other windows must keep their native click behavior.
		-- A draft makes the last home item open immediately if it is hit by mistake.
		lua([[
			vim.cmd.write()
			local draft = vim.fn.bufadd(vim.g.notes_root .. "/draft.md")
			vim.fn.bufload(draft)
			vim.api.nvim_buf_set_lines(draft, 0, -1, false, { "draft" })
			vim.cmd.vsplit()
			vim.cmd.NotesBrowse()
			Home = vim.api.nvim_get_current_win()
		]])
		for _, case in ipairs({ { 30, 2, "true" }, { 5, 28, "false" } }) do
			lua("vim.api.nvim_set_current_win(Home) vim.cmd.redraw()")
			for _, event in ipairs({ "press", "release" }) do
				rpc("input_mouse", "left", event, "", 0, case[1], case[2])
			end
			vim.wait(100)
			await("(vim.api.nvim_get_current_win() == Home) == " .. case[3])
			assert(lua("return vim.bo[vim.api.nvim_win_get_buf(Home)].filetype") == "notes-home")
		end
	end, debug.traceback)
	fn.jobstop(child)
	fn.jobwait({ child }, 1000)
	assert(ok, err)
	print("PASS typed [[ completion and mouse selection in a 32x48 UI")
end

local function test()
	require("config.gamepad").setup()
	for _, key in ipairs({ "y", "f", "V", "M", "#", "T", "D", "x" }) do
		assert(fn.maparg(",n" .. key, "n", false, true).desc)
	end
	local a = fixture("projects/甲/解 法.md", {
		"# 技術筆記",
		"跨專案摘要",
		"#網路 #linux",
		"[[起 點]]",
		"- [ ] 排查",
		"* [X] 已完成",
	})
	local b = fixture("projects/乙/解 法.md", { "# 技術筆記", "乙摘要", "#網路", "1. [ ] 另一項" })
	local source = fixture("inbox/起 點.md", {
		"# 入口",
		"參考 [[projects/甲/解 法]] 和 [[projects/甲/解 法]]",
		"[[解 法]]",
		"[[失效]]",
		"```md",
		"#假 [[projects/甲/解 法]]",
		"- [ ] 假待辦",
		"```",
		"`#假 [[projects/甲/解 法]]`",
		"~~~",
		"#假",
		"~~~",
		"    [[projects/甲/解 法]] #假",
		"",
	})
	local src = edit(source)
	press("G,ny")
	select("乙/解 法.md")
	assert(fn.getline(14) == "[[projects/乙/解 法]]", fn.getline(14))
	press("3G0,nf")
	assert(table.remove(warnings):find("同名"))
	press("4G0,nf")
	assert(table.remove(warnings):find("找不到"))
	press("2G0lll")
	local cursor = api.nvim_win_get_cursor(0)
	press(",nf")
	assert(api.nvim_buf_get_name(0) == a)
	press("4G0,nf")
	assert(api.nvim_get_current_buf() == src and vim.bo.modified)
	press(",nq")
	select("保留在 Buffer")
	assert(api.nvim_buf_get_name(0) == a and fn.line(".") == 4)
	press(",nq")
	assert(api.nvim_get_current_buf() == src and vim.deep_equal(cursor, api.nvim_win_get_cursor(0)))
	press(",nf,nV")
	assert(#rows() == 1, vim.inspect(rows()))
	select("起 點.md:2  參考")
	assert(api.nvim_get_current_buf() == src and fn.col(".") == #"參考 " + 1)
	assert(fn.readfile(source)[14] == "")
	print("PASS path insertion, ambiguity, broken links, cycles, repeated and code references, cursor return")

	local draft = edit(root .. "/未存.md")
	api.nvim_buf_set_lines(0, 0, -1, false, { "# 草稿", "未存摘要", "#linux #網路", "[[入口]]" })
	vim.cmd.buffer(src)
	press(",nV")
	assert(#rows() == 2, vim.inspect(rows()))
	select("未存.md:4")
	assert(api.nvim_get_current_buf() == draft)
	press(",nq")
	select("保留在 Buffer")
	local clean = fixture("知識.md", { "[[起 點]] [[inbox/起 點.md]] `[[入口]]`" })
	press(",nz")
	select("knowledge/入口.md")
	assert(#rows() == 5 and fn.getline(1):find("取消"), vim.inspect(rows()))
	press("<Esc>")
	assert(fn.filereadable(source) == 1 and fn.readfile(clean)[1]:find("起 點"))
	press(",nz")
	select("knowledge/入口.md")
	select("確認搬移")
	assert(api.nvim_buf_get_name(0) == root .. "/knowledge/入口.md", vim.inspect(warnings))
	assert(vim.bo.modified and fn.getline(14):find("乙") and fn.readfile(api.nvim_buf_get_name(0))[14] == "")
	assert(fn.readfile(clean)[1] == "[[knowledge/入口]] [[knowledge/入口]] `[[入口]]`", fn.readfile(clean)[1])
	assert(fn.readfile(a)[4] == "[[knowledge/入口]]")
	assert(vim.bo[draft].modified and api.nvim_buf_get_lines(draft, 3, 4, false)[1] == "[[knowledge/入口]]")
	assert(fn.filereadable(root .. "/未存.md") == 0)
	-- A change after the preview must not be overwritten by stale byte offsets.
	press(",nM")
	select("archive/入口.md")
	api.nvim_buf_set_lines(draft, 3, 4, false, { "再改 [[knowledge/入口]]" })
	select("確認搬移")
	assert(table.remove(warnings):find("重新預覽") and fn.filereadable(root .. "/archive/入口.md") == 0)
	assert(api.nvim_buf_get_lines(draft, 3, 4, false)[1]:find("再改"))
	-- Every moved note stays writable, including one that links to itself.
	local own = edit(fixture("inbox/自己.md", { "# [草稿] TCP/IP", "[[自己]] 見此" }))
	press(",nM")
	select("knowledge/-草稿- TCP-IP.md")
	select("確認搬移")
	local moved = api.nvim_buf_get_name(own)
	assert(#warnings == 0 and not vim.bo.modified, vim.inspect(warnings))
	assert(fn.readfile(moved)[2]:find("[[knowledge/-草稿- TCP-IP]]", 1, true))
	vim.cmd("silent write")
	vim.cmd.buffer(src)
	vim.cmd("silent write")
	assert(fn.readfile(api.nvim_buf_get_name(src))[14]:find("乙"))
	assert(fn.delete(moved) == 0)
	vim.cmd.bwipeout(own)

	local notes_index = require("config.notes_index")
	local syntax = fixture("語法.md", {
		"# TCP/IP",
		"- [ ] 外",
		"    - [ ] 內",
		"\t- [x] 內二",
		"",
		"段落",
		"",
		"    - [ ] 程式碼",
		"```x``` 行內",
		"- [ ] 尾",
	})
	local data, found = notes_index.read(root), {}
	assert(notes_index.resolve(data, "TCP/IP").path == syntax)
	for _, task in ipairs(data.tasks) do
		if task.item.path == syntax then
			table.insert(found, task.line)
		end
	end
	assert(vim.deep_equal(found, { 2, 3, 4, 10 }), vim.inspect(found))
	fn.delete(syntax)
	print("PASS moved notes stay writable, bracketed names, nested tasks and inline fences")
	print("PASS preview, cancel, confirmed move, stale preview and clean vs unsaved sources")

	for _, size in ipairs({ { 32, 48 }, { 68, 12 }, { 120, 40 } }) do
		vim.o.columns, vim.o.lines = unpack(size)
		vim.cmd("NotesMenu")
		select("開啟筆記連結")
		select("乙/解 法")
		assert(api.nvim_buf_get_name(0) == b)
		press("<BS>")
		assert(api.nvim_get_current_buf() == src)
		press("<Space>")
		select("標籤搜尋")
		assert(#rows() == 3, vim.inspect(rows()))
		select("#網路")
		select("查看交集")
		assert(#rows() == 3)
		press("<BS>")
		select("#linux")
		select("查看交集")
		assert(#rows() == 2, vim.inspect(rows()))
		select("跨專案摘要")
		assert(api.nvim_buf_get_name(0) == a)
		press("<Space>")
		select("待辦清單")
		assert(#rows() == 5, vim.inspect(rows()))
		select("專案")
		select("乙")
		select("狀態")
		assert(#rows() == 3)
		select("另一項")
		assert(api.nvim_buf_get_name(0) == b and fn.line(".") == 4)
		press("<Space>")
		select("切換本行待辦")
		assert(fn.getline(4) == "1. [x] 另一項" and fn.readfile(b)[4] == "1. [ ] 另一項")
		press("<Space>")
		select("復原")
		assert(vim.deep_equal(rows(), fn.readfile(b)) and not vim.bo.modified)
		press("<BS>")
		assert(api.nvim_buf_get_name(0) == a)
		press("<Space>")
		select("待辦清單")
		select("狀態")
		select("狀態")
		assert(#rows() == 3 and fn.getline(3):find("已完成"))
		press("<BS>")
		assert(fn.getline(1):find("儲存"))
		press("<Esc>")
		press("<BS>")
		assert(api.nvim_get_current_buf() == src)
		press("<Esc>")
		print("PASS tags, intersection, project/status filters, jump, toggle, native undo, back", unpack(size))
	end
	local work = tmp .. "/測試專案"
	fn.mkdir(work .. "/.git", "p")
	edit(work .. "/main.lua")
	for _, name in ipairs({ "技術筆記", "故障排除", "專案", "日誌" }) do
		fixture("templates/" .. name .. ".md", { "# " .. name, "{{date}} {{project}}", "{{project_dir}}" })
	end
	press(",nT")
	assert(#rows() == 4)
	press("<Esc>")
	assert(api.nvim_buf_get_name(0) == work .. "/main.lua")
	press(",nT")
	select("故障排除")
	assert(
		fn.getline(1) == "# 故障排除" and fn.getline(2) == os.date("%Y-%m-%d") .. " 測試專案",
		vim.inspect(rows())
	)
	assert(fn.getline(3) == work and vim.bo.modified)
	local created = api.nvim_buf_get_name(0)
	press(",nw")
	press(",nT")
	select("日誌")
	assert(api.nvim_buf_get_name(0) ~= created and fn.readfile(created)[1] == "# 故障排除")
	assert(fn.readfile(root .. "/templates/故障排除.md")[2] == "{{date}} {{project}}")
	assert(#warnings == 0, vim.inspect(warnings))
	print("PASS four template choices, cancel, substitution, creation without overwrite")
	test_input()
end
local ok, err = xpcall(test, debug.traceback)
fn.delete(tmp, "rf")
assert(ok, err)
