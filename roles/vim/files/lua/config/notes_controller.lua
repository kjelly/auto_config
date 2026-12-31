-- Buffer mappings are shared across windows. Install only while the notes window
-- has focus and put back any existing buffer-local mappings when it loses focus.
local api, fn = vim.api, vim.fn
local M = {}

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
		end)
	end
end

return M
