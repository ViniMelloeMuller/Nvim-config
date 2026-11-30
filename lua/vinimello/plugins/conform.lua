--- Formatação automática ao salvar e operador `gq` via conform.nvim
local format_on_save_ft = {
	python = true,
	tex = true,
	plaintex = true,
	bib = true,
	c = true,
	cpp = true,
	go = true,
	markdown = true,
	json = true,
	jsonc = true,
	yaml = true,
	toml = true,
	sh = true,
	bash = true,
}

---@param ft string
---@return boolean
local function is_enabled_ft(ft)
	if format_on_save_ft[ft] then
		return true
	end
	for _, part in ipairs(vim.split(ft, ".", { plain = true })) do
		if format_on_save_ft[part] then
			return true
		end
	end
	return false
end

---@param bufnr integer
---@param ... string
---@return string
local function first(bufnr, ...)
	local conform = require("conform")
	for i = 1, select("#", ...) do
		local formatter = select(i, ...)
		if conform.get_formatter_info(formatter, bufnr).available then
			return formatter
		end
	end
	return select(1, ...)
end

return {
	"stevearc/conform.nvim",
	event = { "BufWritePre" },
	cmd = { "ConformInfo" },
	---@module "conform"
	---@type conform.setupOpts
	opts = {
		formatters_by_ft = {
			python = { "ruff_organize_imports", "ruff_format" },
			tex = { "tex-fmt" },
			plaintex = { "tex-fmt" },
			bib = { lsp_format = "fallback" },
			c = { "clang-format" },
			cpp = { "clang-format" },
			go = { "gofmt" },
			markdown = function(bufnr)
				-- Usa helper para não interromper antes de `injected` (stop_after_first abortaria a cadeia)
				return { first(bufnr, "prettier", "deno_fmt"), "injected" }
			end,
			json = { "prettier", "deno_fmt", stop_after_first = true },
			jsonc = { "prettier", "deno_fmt", stop_after_first = true },
			yaml = { "prettier", "deno_fmt", stop_after_first = true },
			toml = { "taplo" },
			sh = { "shfmt" },
			bash = { "shfmt" },
		},
		default_format_opts = {
			lsp_format = "fallback",
		},
		-- Restringe o format-on-save aos filetypes escolhidos (preserva TABs em Lua/AGENTS.md)
		format_on_save = function(bufnr)
			if not is_enabled_ft(vim.bo[bufnr].filetype) then
				return nil
			end
			return { timeout_ms = 1000, lsp_format = "fallback" }
		end,
		formatters = {
			injected = {
				options = {
					ignore_errors = true,
					lang_to_ft = {
						bash = "sh",
						latex = "tex",
					},
				},
			},
		},
	},
	init = function()
		vim.o.formatexpr = "v:lua.require'conform'.formatexpr()"
	end,
}
