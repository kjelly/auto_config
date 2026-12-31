-- Keep the picker transient; the selected note opens in its owning split.
local api = vim.api
local library = require("config.notes_library")
local M = {}

local function modified(root)
	return vim.tbl_filter(function(b)
		if not api.nvim_buf_is_loaded(b) or not vim.bo[b].modified or vim.bo[b].buftype ~= "" then
			return false
		end
		local path = api.nvim_buf_get_name(b)
		local rel = vim.fs.relpath(root, path)
		return rel
			and rel:lower():match("%.md$")
			and not rel:match("^%.")
			and not rel:find("/%.")
			and vim.uv.fs_realpath(path) == path
	end, api.nvim_list_bufs())
end

local function return_to(win, buf, fn)
	vim.schedule(function()
		if not api.nvim_win_is_valid(win) or api.nvim_win_get_buf(win) ~= buf then
			return
		end
		api.nvim_set_current_win(win)
		local ok, err = pcall(fn)
		if not ok then
			vim.notify(tostring(err), vim.log.levels.WARN)
		end
	end)
end

-- Use numeric indices so duplicate headings and colons in paths are unambiguous.
function M.list(title, items, select, opts)
	if #items == 0 then
		return vim.notify("沒有" .. title)
	end
	local win, buf = api.nvim_get_current_win(), api.nvim_get_current_buf()
	local labels = {}
	for i, item in ipairs(items) do
		labels[i] = i .. "  " .. item.label
	end
	local function selected(rows)
		return items[tonumber((rows[1] or ""):match("^%d+"))]
	end
	opts = opts
		or {
			no_hide = true,
			prompt = title .. " > ",
			fzf_opts = { ["--no-sort"] = true, ["--no-multi"] = true },
			actions = {},
		}
	opts.previewer = false
	if items[1].path then
		opts.preview = function(rows)
			return library.preview(selected(rows))
		end
		opts.fzf_opts["--preview-window"] = vim.o.columns < 115 and "down:40%:wrap" or "right:42%:wrap"
	end
	opts.actions.enter = function(rows, o)
		local item = selected(rows)
		if item then
			return_to(win, buf, function()
				select(item, o and o.last_query or "")
			end)
		end
	end
	require("fzf-lua").fzf_exec(labels, opts)
end

function M.pick(root, win, open, mode, query)
	local ok, fzf = pcall(require, "fzf-lua")
	if not ok or vim.fn.executable("rg") == 0 or vim.fn.executable("fzf") == 0 then
		vim.notify("筆記搜尋需要 fzf-lua、fzf 與 ripgrep", vim.log.levels.WARN)
		return
	end
	local buffers = modified(root)
	mode = mode or "live_grep"
	if mode == "lines" and #buffers == 0 then
		mode = "live_grep"
	end
	local names = { live_grep = "全文", files = "標題／檔名", lines = "未儲存" }
	local next_mode = ({ live_grep = "files", files = #buffers > 0 and "lines" or "live_grep", lines = "live_grep" })[mode]
	local buf = api.nvim_win_get_buf(win)
	local function back(fn)
		return_to(win, buf, fn)
	end
	local opts = {
		no_hide = true,
		headers = false,
		cwd = root,
		prompt = names[mode] .. " > ",
		file_icons = false,
		git_icons = false,
		fzf_opts = {
			["--multi"] = false,
			["--no-multi"] = true,
			["--header"] = "Tab" .. names[next_mode] .. " Enter開啟 Esc返回",
		},
		actions = {
			["enter"] = function(selected, o)
				if not selected[1] then
					return
				end
				local entry = require("fzf-lua.path").entry_to_file(selected[1], o)
				local path = mode == "lines" and entry.bufname or entry.path
				local last = o.last_query or ""
				back(function()
					open({
						path = vim.fs.normalize(path),
						line = entry.line > 0 and entry.line or nil,
						resume = function()
							M.pick(root, win, open, mode, last)
						end,
					})
				end)
			end,
			["tab"] = function(_, o)
				local last = o.last_query or ""
				back(function()
					M.pick(root, win, open, next_mode, last)
				end)
			end,
		},
	}
	if mode == "live_grep" then
		opts.search = query or ""
		opts.no_esc = true
		opts.rg_glob = false
		opts.rg_opts =
			"--column --line-number --no-heading --color=always --fixed-strings -i --no-ignore --iglob '*.md' -e"
	elseif mode == "files" then
		opts.query = query
		return M.list("筆記", library.all(root), function(item, last)
			item.resume = function()
				M.pick(root, win, open, mode, last)
			end
			open(item)
		end, opts)
	else
		opts.query = query
		opts.buffers = buffers
	end
	fzf[mode](opts)
end
return M
