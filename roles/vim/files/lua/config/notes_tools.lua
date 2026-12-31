local api, fn = vim.api, vim.fn
local index = require("config.notes_index")
local gamepad = require("config.gamepad")
local M = {}

local function show(title, items, parent)
	if #items == 0 then
		table.insert(items, { label = "沒有結果 · 返回", action = parent or function() end })
	end
	gamepad.choose(title, items, gamepad.open, nil, parent)
end

local function sorted(set)
	local keys = vim.tbl_keys(set)
	table.sort(keys)
	return keys
end

local function location(row)
	return ("%s:%d  %s"):format(row.item.rel, row.line, vim.trim(row.text))
end

function M.insert(data, parent)
	local items = {}
	for _, item in ipairs(data.files) do
		table.insert(items, {
			label = item.title .. " · " .. item.rel,
			action = function()
				api.nvim_put({ "[[" .. item.link .. "]]" }, "c", false, true)
			end,
		})
	end
	show("插入連結", items, parent)
end

function M.follow(data, jump, parent)
	local function follow(link)
		local target = index.resolve(data, link.name)
		if not target then
			local reason = target == false and "同名筆記，請指定路徑" or "找不到筆記"
			return vim.notify(reason .. "：" .. link.name, vim.log.levels.WARN)
		end
		jump(target)
	end
	local row, col = unpack(api.nvim_win_get_cursor(0))
	local items = {}
	for _, item in ipairs(data.files) do
		if item.path == api.nvim_buf_get_name(0) then
			for _, link in ipairs(item.links) do
				if not parent and row == link.line and col >= link.col and col < link.stop then
					return follow(link)
				end
				table.insert(items, {
					label = link.line .. " · " .. link.name,
					action = function()
						follow(link)
					end,
				})
			end
		end
	end
	show("開啟連結", items, parent)
end

function M.backlinks(data, jump, parent)
	local items = {}
	for _, row in ipairs(index.references(data, api.nvim_buf_get_name(0))) do
		table.insert(items, {
			label = location(row),
			action = function()
				jump(row.item, row.line, row.cols[1].col)
			end,
		})
	end
	show("反向引用", items, parent)
end

function M.tags(data, jump, parent)
	local selected = {}
	local function filters()
		local results = {}
		for _, item in ipairs(data.files) do
			local include = true
			for tag in pairs(selected) do
				if not item.tags[tag] then
					include = false
					break
				end
			end
			if include then
				table.insert(results, {
					label = item.label,
					action = function()
						jump(item)
					end,
				})
			end
		end
		local items = {
			{
				label = ("查看交集 (%d)  %s"):format(#results, table.concat(sorted(selected), " + ")),
				action = function()
					show("標籤搜尋", results, filters)
				end,
			},
		}
		for _, tag in ipairs(sorted(data.tags)) do
			table.insert(items, {
				label = (selected[tag] and "[x] #" or "[ ] #") .. tag,
				action = function()
					selected[tag] = not selected[tag] or nil
					filters()
				end,
			})
		end
		show("選擇標籤", items, parent)
	end
	filters()
end

function M.tasks(data, jump, parent)
	local projects, project, status = {}, nil, 1
	local states = { "全部", "未完成", "已完成" }
	for _, task in ipairs(data.tasks) do
		projects[task.project] = true
	end
	local function list()
		local function select_project()
			local items = {
				{
					label = "全部專案",
					action = function()
						project = nil
						list()
					end,
				},
			}
			for _, name in ipairs(sorted(projects)) do
				table.insert(items, {
					label = name,
					action = function()
						project = name
						list()
					end,
				})
			end
			show("選擇專案", items, list)
		end
		local items = {
			{ label = "專案 · " .. (project or "全部"), action = select_project },
			{
				label = "狀態 · " .. states[status] .. " ↻",
				action = function()
					status = status % #states + 1
					list()
				end,
			},
		}
		for _, task in ipairs(data.tasks) do
			if (not project or project == task.project) and (status == 1 or task.done == (status == 3)) then
				table.insert(items, {
					label = location(task),
					action = function()
						jump(task.item, task.line, task.col)
					end,
				})
			end
		end
		show("待辦 · " .. (#items - 2), items, parent)
	end
	list()
end

function M.templates(root, project, capture, parent)
	local dir = vim.fs.joinpath(root, "templates")
	if vim.uv.fs_realpath(dir) ~= dir then
		return vim.notify("請先在 templates/ 建立 Markdown 模板")
	end
	local values = { date = os.date("%Y-%m-%d"), project = vim.fs.basename(project), project_dir = project }
	local items = {}
	for name, kind in vim.fs.dir(dir) do
		if kind == "file" and name:lower():match("%.md$") then
			table.insert(items, {
				label = name,
				action = function()
					local path = vim.fs.joinpath(dir, name)
					local b = fn.bufnr(path)
					local lines = b ~= -1 and fn.bufloaded(b) == 1 and api.nvim_buf_get_lines(b, 0, -1, false)
						or fn.readfile(path)
					for i, line in ipairs(lines) do
						lines[i] = line:gsub("{{(%w[_%w]*)}}", values)
					end
					capture(lines)
				end,
			})
		end
	end
	table.sort(items, function(a, b)
		return a.label < b.label
	end)
	show("從模板新增", items, parent)
end

function M.preview(rows, name, apply, parent)
	local items = {
		{ label = "取消", action = function() end },
		{ label = "確認搬移並更新 → " .. name, action = apply },
	}
	for _, row in ipairs(rows) do
		table.insert(items, {
			label = location(row),
			action = function()
				M.preview(rows, name, apply, parent)
			end,
		})
	end
	show("受影響的引用 · " .. #rows, items, parent)
end

return M
