-- Buffer mappings are shared across windows. Install only while the notes window
-- has focus and put back any existing buffer-local mappings when it loses focus.
local api, fn = vim.api, vim.fn
local M = {}

-- Keep hints scoped to the same focused window as the mappings.
function M.hints(win, group)
	local wo = vim.wo[win][0]
	local active, prior, bar
	local function refresh()
		if not active or api.nvim_get_current_win() ~= win then
			return
		end
		local mode = fn.mode()
		if mode == "i" then
			bar = " 輸入中 · Esc 完成輸入"
		elseif mode == "v" or mode == "V" or mode == "\022" then
			bar = " 方向鍵選取 · Space 操作 · Esc 取消"
		else
			local enter = vim.b.notes_capture and "儲存返回" or "輸入"
			bar = " Enter " .. enter .. "  Space 操作  Tab 大綱"
			if api.nvim_win_get_width(win) >= 56 then
				bar = bar .. "  BS 返回  Esc 退出"
			end
		end
		wo.winbar = bar
	end
	api.nvim_create_autocmd({ "ModeChanged", "WinResized" }, { group = group, callback = refresh })
	-- Refresh after the draft's own write hook has cleared its capture flag.
	api.nvim_create_autocmd("BufWritePost", { group = group, callback = vim.schedule_wrap(refresh) })
	-- A split inherits its parent's options before WinLeave can restore them.
	api.nvim_create_autocmd("WinNew", {
		group = group,
		callback = function()
			if vim.wo.winbar == bar then
				vim.wo[0][0].winbar = prior
			end
		end,
	})
	return function(enabled)
		active = enabled
		if active then
			prior = wo.winbar
			refresh()
		elseif wo.winbar == bar then
			wo.winbar = prior
		end
	end
end

function M.attach(buf, dispatch)
	local saved = {}
	local function bind(mode, key, action)
		local prior = fn.maparg(key, mode, false, true)
		local function handler()
			dispatch(action)
		end
		vim.keymap.set(mode, key, handler, {
			buffer = buf,
			silent = true,
			nowait = key ~= "<Space>",
			desc = "Notes: " .. action,
		})
		table.insert(saved, { mode = mode, key = key, prior = prior, handler = handler })
	end
	for key, action in pairs({
		["<Left>"] = "previous",
		h = "previous",
		["<Right>"] = "next",
		l = "next",
		["<Up>"] = "up",
		k = "up",
		["<Down>"] = "down",
		j = "down",
		["<BS>"] = "back",
		["<C-h>"] = "back",
		["<Esc>"] = "exit",
		["<CR>"] = "insert",
		["<Tab>"] = "outline",
		["<Space>"] = "actions",
	}) do
		bind("n", key, action)
	end
	bind("x", "<Space>", "selection")
	-- Keep both lengths in the same local mapping table. Space remains
	-- a prefix for LocalLeader as well as the gamepad menu.
	bind("n", "<Space><Space>", "gamepad")
	bind("x", "<Space><Space>", "gamepad")
	return function()
		if not api.nvim_buf_is_valid(buf) then
			return
		end
		api.nvim_buf_call(buf, function()
			for _, m in ipairs(saved) do
				local current = fn.maparg(m.key, m.mode, false, true)
				if current.callback == m.handler then
					vim.keymap.del(m.mode, m.key, { buffer = buf })
					if m.prior.buffer == 1 then
						fn.mapset(m.mode, false, m.prior)
					end
				end
			end
			-- On a fresh note our Space mapping can precede which-key's deferred
			-- trigger registration. Let it retry after removing both Space maps.
			local wk = package.loaded["which-key.buf"]
			if wk and wk.get and vim.tbl_isempty(fn.maparg(" ", "n", false, true)) then
				wk.get({ buf = buf, mode = "n", update = true })
			end
		end)
	end
end

return M
