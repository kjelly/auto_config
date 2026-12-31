local api, fn = vim.api, vim.fn
local ns = api.nvim_create_namespace("notes-selection")
local M = {}
-- Cursor columns are byte offsets. Include the last character and its combining marks.
local function range(a, b)
	if a[1] > b[1] or (a[1] == b[1] and a[2] > b[2]) then
		a, b = b, a
	end
	local line = api.nvim_buf_get_lines(0, b[1] - 1, b[1], false)[1]
	local last = #line == 0 and 0 or fn.byteidx(line, fn.charidx(line, b[2]) + 1)
	return { a[1] - 1, a[2], b[1] - 1, last < 0 and #line or last }
end

function M.start(ui, opts)
	local p = { title = opts.title, lines = opts.lines or { "" }, row = opts.row or 1, edit = true }
	local function cursor()
		return api.nvim_win_get_cursor(0)
	end
	local function read()
		return api.nvim_buf_get_lines(0, 0, -1, false)
	end
	local function paint()
		api.nvim_buf_clear_namespace(0, ns, 0, -1)
		p.hint = opts.search and "Enter 搜尋  Tab 修正  Space 操作  BS 返回"
			or "Enter 儲存  Tab 修正  Space 操作  BS 返回"
		if p.fix then
			p.hint = "方向鍵移動  Space 選取  Enter 插入  BS 返回"
			if p.anchor then
				local r = range(p.anchor, cursor())
				api.nvim_buf_set_extmark(
					0,
					ns,
					r[1],
					r[2],
					{ end_row = r[3], end_col = r[4], hl_group = "Visual", hl_eol = true }
				)
				p.hint = "方向鍵選取  Enter 取代  Tab 操作  BS 取消"
			end
		end
		ui.caption(p)
	end
	local function input(append)
		p.previous = { lines = read(), pos = cursor() }
		p.typing = true
		p.hint = opts.search and "輸入關鍵字  Enter 搜尋  Esc 檢查" or "語音或鍵盤輸入  Esc 檢查"
		ui.caption(p)
		vim.bo.modifiable = true
		if p.anchor then
			local r = range(p.anchor, cursor())
			api.nvim_buf_set_text(0, r[1], r[2], r[3], r[4], { "" })
			p.replace = true
			p.empty = read()
			api.nvim_buf_clear_namespace(0, ns, 0, -1)
			api.nvim_win_set_cursor(0, { r[1] + 1, r[2] })
			append = r[2] >= #api.nvim_get_current_line()
		end
		if append then
			vim.cmd.startinsert({ bang = true })
		else
			vim.cmd.startinsert()
		end
	end
	local function restore()
		if not p.previous then
			return
		end
		p.lines = p.previous.lines
		local pos = p.previous.pos
		p.previous = nil
		p.fix, p.anchor = nil, nil
		p.view = { lnum = pos[1], col = pos[2] }
		ui.render()
	end
	local function commit()
		local ok, err = pcall(opts.accept, read())
		if not ok then
			vim.notify(tostring(err), vim.log.levels.WARN)
			if opts.copy then
				ui.menu("無法儲存", { "繼續編輯", "另存至收件匣" }, function(i)
					if i == 2 then
						opts.copy(read())
					end
				end)
			end
		end
	end
	p.leave = function()
		p.typing = false
		vim.bo.modifiable = false
		p.lines = read()
		p.anchor, p.fix = nil, nil
		if p.replace and vim.deep_equal(p.lines, p.empty) then
			restore()
		end
		p.replace = nil
		paint()
		if p.submit then
			p.submit = nil
			commit()
		end
	end
	p.enterInput = function()
		if opts.search then
			p.submit = true
			return "<Esc>"
		end
		return "<CR>"
	end
	p.paint = paint
	p.key = function(k)
		if k == "BS" or k == "Esc" then
			if p.anchor then
				p.anchor = nil
				paint()
			elseif p.fix then
				p.fix = false
				paint()
			elseif opts.search or vim.deep_equal(read(), opts.lines or { "" }) then
				ui.pop()
			else
				ui.menu("未儲存的草稿", { "繼續編輯", "儲存", "放棄變更" }, function(i)
					if i == 2 then
						commit()
					elseif i == 3 then
						ui.pop()
					end
				end)
			end
		elseif k == "Tab" then
			if p.anchor then
				local r = range(p.anchor, cursor())
				local text = api.nvim_buf_get_text(0, r[1], r[2], r[3], r[4], {})
				ui.menu(
					"選取文字",
					{ "取代", "複製至暫存器", "另存為新筆記", "刪除選取範圍" },
					function(i)
						if i == 1 then
							input(false)
						elseif i == 2 then
							fn.setreg('"', text, "v")
							p.anchor = nil
							paint()
						elseif i == 3 then
							ui.capture(text)
						else
							p.previous = { lines = read(), pos = cursor() }
							vim.bo.modifiable = true
							api.nvim_buf_set_text(0, r[1], r[2], r[3], r[4], { "" })
							vim.bo.modifiable = false
							p.lines = read()
							p.anchor, p.fix = nil, nil
							paint()
						end
					end
				)
			else
				p.fix = not p.fix
				paint()
			end
		elseif k == "Space" then
			if p.fix then
				p.anchor = not p.anchor and cursor() or nil
				paint()
			else
				ui.menu("編輯", { "接續輸入", "復原上次輸入", "重新輸入", "選取文字" }, function(i)
					if i == 1 then
						input(true)
					elseif i == 2 then
						restore()
					elseif i == 3 then
						api.nvim_win_set_cursor(0, { 1, 0 })
						p.anchor = cursor()
						api.nvim_win_set_cursor(0, { fn.line("$"), 0 })
						vim.cmd("normal! $")
						input(false)
					else
						p.fix = true
						p.anchor = cursor()
						paint()
					end
				end)
			end
		elseif k == "CR" then
			if p.fix then
				input(false)
			else
				commit()
			end
		else
			ui.motion(k, p.fix)
			paint()
		end
	end
	ui.push(p)
	if opts.selecting then
		p.fix = true
		p.anchor = cursor()
		paint()
	end
	if opts.auto then
		input(false)
	end
end
return M
