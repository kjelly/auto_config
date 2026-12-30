local langservers = { "efm", "ty", "nushell", "tombi" }
if vim.fn.executable("node") == 1 then
	table.insert(langservers, "yamlls")
end
if vim.fn.executable("go") == 1 then
	table.insert(langservers, "gopls")
end

return {
	"mason-org/mason-lspconfig.nvim",
	event = { "BufReadPre", "BufNewFile" },
	dependencies = { { "mason-org/mason.nvim", opts = {} }, "hrsh7th/cmp-nvim-lsp" },
	config = function()
		require("mason-lspconfig").setup({
			ensure_installed = vim.tbl_filter(function(server)
				return server ~= "nushell"
			end, langservers),
			automatic_enable = false,
		})

		-- Ensure external linters/formatters for EFM are installed
		local registry = require("mason-registry")
		local efm_tools = { "actionlint", "hadolint", "ruff", "rumdl", "shellcheck", "shfmt", "yamllint" }
		for _, name in ipairs(efm_tools) do
			if registry.has_package(name) then
				local p = registry.get_package(name)
				if not p:is_installed() then
					p:install()
				end
			end
		end

		local efm_filetypes = {
			"sh", "bash", "python", "dockerfile", "yaml", "yaml.github", "yaml.ansible",
			"json", "dosini", "cfg", "gitconfig", "markdown",
		}
		for ft, tool in pairs({ fish = "fish", lua = "luac" }) do
			if vim.fn.executable(tool) == 1 then
				table.insert(efm_filetypes, ft)
			end
		end
		vim.lsp.config("efm", {
			cmd = { "efm-langserver" },
			filetypes = efm_filetypes,
			root_markers = { ".git" },
			init_options = {
				documentFormatting = true,
				documentRangeFormatting = true,
			},
		})
		vim.lsp.config("gopls", {
			cmd = { "gopls" },
			filetypes = { "go", "gomod", "gowork", "gotmpl" },
			root_markers = { "go.work", "go.mod", ".git" },
		})
		vim.lsp.config("ty", {
			cmd = { "ty", "server" },
			filetypes = { "python" },
			root_markers = { "ty.toml", "pyproject.toml", "setup.py", "requirements.txt", ".git" },
		})
		vim.lsp.config("tombi", {
			cmd = { "tombi", "lsp" },
			filetypes = { "toml" },
			root_markers = { "tombi.toml", "pyproject.toml", ".git" },
		})
		if vim.fn.executable("nu") == 1 then
			vim.lsp.config("nushell", {
				cmd = { "nu", "--lsp" },
				filetypes = { "nu" },
				root_markers = { ".git" },
			})
		end

		local capabilities = require("cmp_nvim_lsp").default_capabilities()
		capabilities.textDocument.foldingRange = {
			dynamicRegistration = false,
			lineFoldingOnly = true,
		}
		vim.lsp.config("*", { capabilities = capabilities })
		local group = vim.api.nvim_create_augroup("ConfigLsp", { clear = true })
		vim.api.nvim_create_autocmd("LspAttach", {
			group = group,
			callback = function(args)
				local bufnr = args.buf
				local map = function(mode, lhs, rhs, desc)
					vim.keymap.set(mode, lhs, rhs, { buffer = bufnr, noremap = true, silent = true, desc = desc })
				end
				map("n", "gy", vim.lsp.buf.type_definition, "Go to type definition")
				map({ "n", "v" }, "<leader>la", vim.lsp.buf.code_action, "LSP code action")
				pcall(vim.lsp.inlay_hint.enable, true, { bufnr = bufnr })
				vim.api.nvim_clear_autocmds({ group = group, event = "CursorHoldI", buffer = bufnr })
				vim.api.nvim_create_autocmd("CursorHoldI", {
					group = group,
					buffer = bufnr,
					callback = function()
						for _, client in ipairs(vim.lsp.get_clients({ bufnr = bufnr })) do
							if client:supports_method("textDocument/signatureHelp", bufnr) then
								pcall(vim.lsp.buf.signature_help)
								return
							end
						end
					end,
				})
			end,
		})

		vim.lsp.enable(vim.tbl_filter(function(name)
			local server = vim.lsp.config[name]
			return server and server.cmd and vim.fn.executable(server.cmd[1]) == 1
		end, langservers))
	end,
}
